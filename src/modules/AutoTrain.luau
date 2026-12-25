--[[
	AutoTrain Module v3.1 — Executor-Safe & Non-Blocking (Orchestrator-aware)
	- Walks to player's own ship PunchBag and fires Remotes.TrainStart cleanly
	- Auto-claims Remotes.TrainBoostOffer -> Remotes.TrainBoostClaim
	- Auto Buy & Equip Best PunchBag via Remotes.BuyBar / Remotes.EquipBag using Stats.Ore
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoTrain = {}
AutoTrain.__index = AutoTrain

local DEFAULT_CONFIG = {
	ENABLED = false,
	AUTO_CLAIM_BOOST = true,
	AUTO_UPGRADE_BAG = true,
	RETRY_INTERVAL = 1.5,
}

function AutoTrain.new(orchestrator, overrides)
	local cfg = {}
	for k, v in pairs(DEFAULT_CONFIG) do
		cfg[k] = v
	end
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	return setmetatable({
		orch = orchestrator,
		config = cfg,
		lastStartAttempt = 0,
		lastBagCheck = 0,
		boostConnected = false,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoTrain)
end

function AutoTrain:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoTrain:isTraining()
	return LocalPlayer:GetAttribute("TrainingBar") ~= nil
end

function AutoTrain:getOwnedBags()
	local owned = { [1] = true }
	for _, v in ipairs(Utils.decodeJsonList(LocalPlayer:GetAttribute("OwnedBags"))) do
		if type(v) == "number" then
			owned[v] = true
		end
	end
	local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	for i = 1, tier do
		owned[i] = true
	end
	return owned
end

function AutoTrain:getBoostRemaining()
	local untilTs = LocalPlayer:GetAttribute("TrainBoostUntil")
	if typeof(untilTs) == "number" then
		return math.max(0, untilTs - workspace:GetServerTimeNow())
	end
	return 0
end

function AutoTrain:findMyPunchBag()
	local _, _, hrp = Utils.getCharParts()
	local myUid = LocalPlayer.UserId
	local myShip = Utils.getMyShip()

	if myShip then
		for _, bag in ipairs(CollectionService:GetTagged("PunchBag")) do
			if bag:IsA("Model") and bag:IsDescendantOf(myShip) then
				local base = bag:FindFirstChild("Base")
				if base and base:IsA("BasePart") then
					return bag, base
				end
			end
		end
	end

	local ships = workspace:FindFirstChild("Ships")
	local bestBag = nil
	local bestBase = nil
	local bestDist = math.huge
	for _, bag in ipairs(CollectionService:GetTagged("PunchBag")) do
		if bag:IsA("Model") then
			local onOtherShip = false
			if ships and bag:IsDescendantOf(ships) then
				local cur = bag
				while cur and cur.Parent ~= ships do
					cur = cur.Parent
				end
				if cur and cur:GetAttribute("OwnerUserId") ~= nil and cur:GetAttribute("OwnerUserId") ~= myUid then
					onOtherShip = true
				end
			end
			if not onOtherShip then
				local base = bag:FindFirstChild("Base")
				if base and base:IsA("BasePart") then
					local d = hrp and (base.Position - hrp.Position).Magnitude or 0
					if d < bestDist then
						bestDist = d
						bestBag = bag
						bestBase = base
					end
				end
			end
		end
	end

	return bestBag, bestBase
end

function AutoTrain:walkToBag(base)
	local char, hum, hrp = Utils.getCharParts()
	if not hrp then
		return false
	end

	-- Recover cleanly onto the ship if stranded outside in space or still flying (e.g. right after Rank Up)
	local distFromBag = (hrp.Position - base.Position).Magnitude
	local isFlying = char and char:GetAttribute("Flying") == true
	if isFlying or not Utils.isAboardShip() or distFromBag > 45 then
		self:setStatus("กำลังกลับขึ้นยานเพื่อซ้อม...")
		Utils.returnToMyShip()
		task.wait(0.18)
		char, hum, hrp = Utils.getCharParts()
		if not hrp then
			return false
		end
	end

	local targetCF = nil
	local targetPos = base.Position
	local trainConfig = Utils.getShared("TrainConfig")
	if trainConfig and trainConfig.PickStandPoint and trainConfig.StandCFrame then
		local okStand, standCF = pcall(function()
			local pt = trainConfig.PickStandPoint(base, hrp.Position, nil)
			return trainConfig.StandCFrame(base, pt, hrp.Size.Y * 0.5)
		end)
		if okStand and typeof(standCF) == "CFrame" then
			targetCF = standCF
			targetPos = standCF.Position
		end
	end

	-- If still far from bag (e.g. blocked path or outside deck), snap safely to StandCFrame so we never walk into space!
	if (hrp.Position - targetPos).Magnitude > 22 then
		Utils.setFlight(false)
		if targetCF then
			hrp.CFrame = targetCF
		else
			hrp.CFrame = CFrame.new(targetPos + Vector3.new(0, 2.5, 0), base.Position)
		end
		pcall(function()
			hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
			hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
			local cam = workspace.CurrentCamera
			if cam and hum and hum.Parent then
				cam.CameraType = Enum.CameraType.Custom
				cam.CameraSubject = hum
			end
		end)
		task.wait(0.1)
		return true
	end

	self:setStatus("กำลังเดินไปกระสอบซ้อม...")
	return Utils.walkToPosition(targetPos, 6, function()
		return self.running and self.orch:canRun("Train", self.orch.PRIORITY.TRAIN)
	end)
end

function AutoTrain:tryUpgradeBag()
	if not self.config.AUTO_UPGRADE_BAG then
		return
	end
	local now = os.clock()
	if (now - self.lastBagCheck) < 2.2 then
		return
	end
	self.lastBagCheck = now

	local trainConfig = Utils.getShared("TrainConfig")
	local bars = trainConfig and trainConfig.Bars
	if type(bars) ~= "table" then
		return
	end

	local curTier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local owned = self:getOwnedBags()
	local ore = self.orch:getOre()
	local equipBag = Utils.getRemote("EquipBag")
	local buyBar = Utils.getRemote("BuyBar")

	for i = #bars, curTier + 1, -1 do
		if owned[i] and equipBag then
			local ok, res = pcall(function()
				return equipBag:InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				self:setStatus("สวมกระสอบ: " .. tostring(bars[i].Name))
				return
			end
		end
	end

	for i = #bars, curTier + 1, -1 do
		local bar = bars[i]
		if not owned[i] and type(bar.Cost) == "number" and ore >= bar.Cost and buyBar then
			local ok, res = pcall(function()
				return buyBar:InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				self:setStatus("ซื้อกระสอบใหม่: " .. tostring(bar.Name))
				return
			end
		end
	end
end

function AutoTrain:stopTrainingNow()
	local trainStop = Utils.getRemote("TrainStop")
	if trainStop then
		pcall(function()
			trainStop:FireServer()
		end)
	end
end

function AutoTrain:ensureBoostListener()
	if self.boostConnected then
		return
	end
	local offer = Utils.getRemote("TrainBoostOffer")
	if offer and offer:IsA("RemoteEvent") then
		self.boostConnected = true
		table.insert(self.connections, offer.OnClientEvent:Connect(function(payload)
			if not self.running or not self.config.AUTO_CLAIM_BOOST then
				return
			end
			if type(payload) == "table" and payload.Id ~= nil then
				task.delay(0.35 + math.random() * 0.30, function()
					if self.running and self.config.AUTO_CLAIM_BOOST then
						local claim = Utils.getRemote("TrainBoostClaim")
						if claim then
							pcall(function()
								claim:FireServer(payload.Id)
							end)
						end
					end
				end)
			end
		end))
	end
end

function AutoTrain:stepLoop()
	self:ensureBoostListener()

	if self.config.ENABLED then
		self:tryUpgradeBag()
	end

	if not self.config.ENABLED then
		self.orch:release("Train")
		task.wait(0.4)
		return
	end

	if not self.orch:canRun("Train", self.orch.PRIORITY.TRAIN) then
		self:setStatus("พักชั่วคราว (" .. self.orch:getOwnerLabel() .. ")")
		task.wait(0.35)
		return
	end

	if not self.orch:claim("Train", self.orch.PRIORITY.TRAIN) then
		task.wait(0.35)
		return
	end

	local _, hum, hrp = Utils.getCharParts()
	if not hum or not hrp then
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	self.orch:equipStoneFor("Train")

	if self:isTraining() then
		local boostRem = self:getBoostRemaining()
		if boostRem > 0 then
			self:setStatus(string.format("กำลังซ้อมอัตโนมัติ ⚡ (Boost %.0fs)", boostRem))
		else
			self:setStatus("กำลังซ้อมอัตโนมัติ ✓")
		end
		task.wait(0.45)
		return
	end

	local bag, base = self:findMyPunchBag()
	if not bag or not base then
		self:setStatus("ไม่พบกระสอบซ้อม (PunchBag) บนยาน")
		task.wait(1.2)
		return
	end

	if (hrp.Position - base.Position).Magnitude > 8 then
		local okWalk = self:walkToBag(base)
		if not okWalk then
			task.wait(0.5)
			return
		end
	end

	local now = os.clock()
	local trainStart = Utils.getRemote("TrainStart")
	if trainStart and (now - self.lastStartAttempt) >= self.config.RETRY_INTERVAL then
		self.lastStartAttempt = now
		self:setStatus("เริ่มซ้อมที่กระสอบ...")
		pcall(function()
			trainStart:FireServer(bag)
		end)
	end
	task.wait(0.35)
end

function AutoTrain:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState then
		self.orch:release("Train")
		self:setStatus("ปิดอยู่")
	else
		self:setStatus("กำลังเชื่อมต่อกระสอบซ้อม...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoTrain:isEnabled()
	return self.config.ENABLED
end

function AutoTrain:mountTab(page, palette, onStateChanged)
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local bagInfoLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Bag #1 · Ore: 0",
		TextSize = 11,
		TextColor3 = palette.TextSub,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 22),
		Font = Enum.Font.GothamBold,
		Text = self.statusText,
		TextSize = 12,
		TextColor3 = palette.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local toggleBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 38),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.2 }, toggleBtn)

	local subRow = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, subRow)
	local boostBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, subRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, boostBtn)
	local upgradeBagBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, subRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, upgradeBagBtn)

	local actRow = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, actRow)
	local walkBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, Font = Enum.Font.GothamBold, Text = "เดินไปกระสอบ", TextSize = 11, TextColor3 = palette.TextMain }, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, walkBtn)
	local stopBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, Font = Enum.Font.GothamBold, Text = "หยุดซ้อมตอนนี้", TextSize = 11, TextColor3 = palette.Warn }, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, stopBtn)

	make("TextLabel", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "ซ้อมผ่าน TrainClient จริง + เก็บ Boost อัตโนมัติ + สลับใส่ Heavy Stone เมื่อซ้อม (หลีกทางให้ Raid/Roll/Combat เอง)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, boostBtn.Activated:Connect(function()
		self.config.AUTO_CLAIM_BOOST = not self.config.AUTO_CLAIM_BOOST
		onStateChanged()
	end))
	table.insert(self.connections, upgradeBagBtn.Activated:Connect(function()
		self.config.AUTO_UPGRADE_BAG = not self.config.AUTO_UPGRADE_BAG
		onStateChanged()
	end))
	table.insert(self.connections, walkBtn.Activated:Connect(function()
		task.spawn(function()
			local bag, base = self:findMyPunchBag()
			local ts = Utils.getRemote("TrainStart")
			if bag and base and self:walkToBag(base) and ts then
				pcall(function()
					ts:FireServer(bag)
				end)
			end
		end)
	end))
	table.insert(self.connections, stopBtn.Activated:Connect(function()
		self:setEnabled(false)
		self:stopTrainingNow()
	end))

	return function()
		local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
		local trainConfig = Utils.getShared("TrainConfig")
		local bars = trainConfig and trainConfig.Bars
		local bar = bars and bars[math.clamp(tier, 1, #bars)]
		local barName = bar and tostring(bar.Name) or ("Tier " .. tostring(tier))
		local pwrRep = (bar and bar.PowerPerRep) and Utils.fmtNum(bar.PowerPerRep) or "?"
		bagInfoLbl.Text = string.format("Bag #%d %s (+%s/rep) · Ore: %s", tier, barName, pwrRep, Utils.fmtNum(self.orch:getOre()))
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Train: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Train: ปิดอยู่"
		end

		boostBtn.BackgroundColor3 = self.config.AUTO_CLAIM_BOOST and palette.AccentDim or palette.BtnAlt
		boostBtn.Text = self.config.AUTO_CLAIM_BOOST and "เก็บ Boost: เปิด" or "เก็บ Boost: ปิด"
		upgradeBagBtn.BackgroundColor3 = self.config.AUTO_UPGRADE_BAG and palette.AccentDim or palette.BtnAlt
		upgradeBagBtn.Text = self.config.AUTO_UPGRADE_BAG and "ซื้อกระสอบ: เปิด" or "ซื้อกระสอบ: ปิด"
	end
end

function AutoTrain:start()
	if self.running then
		return
	end
	self.running = true
	self.loopThread = task.spawn(function()
		while self.running do
			local ok, err = pcall(function()
				self:stepLoop()
			end)
			if not ok then
				warn("[AutoTrain] " .. tostring(err))
				task.wait(1)
			end
		end
	end)
end

function AutoTrain:destroy()
	self.running = false
	self.orch:release("Train")
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoTrain
