--!strict
--[[
	AutoTrain Module (Destroy Planets for Powers)
	- Walks to the player's own ship PunchBag and fires Remotes.TrainStart cleanly
	  (lets the game's own TrainClient handle legal RepTime punches with zero spam)
	- Auto-claims Remotes.TrainBoostOffer via Remotes.TrainBoostClaim
	- Optional Auto Buy & Equip Best PunchBag via Remotes.BuyBar / Remotes.EquipBag using Stats.Ore
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer

local AutoTrain = {}
AutoTrain.__index = AutoTrain

export type Config = {
	ENABLED: boolean,
	AUTO_CLAIM_BOOST: boolean,
	AUTO_UPGRADE_BAG: boolean,
	RETRY_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	AUTO_CLAIM_BOOST = true,
	AUTO_UPGRADE_BAG = false,
	RETRY_INTERVAL = 1.5,
}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		(obj :: any)[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function fmtNum(n: number): string
	if n ~= n then
		return "0"
	end
	local absN = math.abs(n)
	local suffixes = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local idx = 1
	while absN >= 1000 and idx < #suffixes do
		absN /= 1000
		idx += 1
	end
	if idx == 1 then
		return tostring(math.floor(n + 0.5))
	end
	local sign = if n < 0 then "-" else ""
	if absN >= 100 then
		return string.format("%s%.0f%s", sign, absN, suffixes[idx])
	elseif absN >= 10 then
		return string.format("%s%.1f%s", sign, absN, suffixes[idx])
	end
	return string.format("%s%.2f%s", sign, absN, suffixes[idx])
end

function AutoTrain.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local shared = ReplicatedStorage:WaitForChild("Shared", 5)
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 5)
	local okCfg, trainConfig = pcall(function()
		return shared and require(shared:WaitForChild("TrainConfig", 5) :: ModuleScript)
	end)

	local self = setmetatable({
		config = cfg :: Config,
		trainConfig = if okCfg and type(trainConfig) == "table" then trainConfig else nil,
		trainStart = (remotes and remotes:WaitForChild("TrainStart", 5)) :: RemoteEvent?,
		trainStop = (remotes and remotes:WaitForChild("TrainStop", 5)) :: RemoteEvent?,
		trainBoostOffer = (remotes and remotes:FindFirstChild("TrainBoostOffer")) :: RemoteEvent?,
		trainBoostClaim = (remotes and remotes:FindFirstChild("TrainBoostClaim")) :: RemoteEvent?,
		buyBar = (remotes and remotes:FindFirstChild("BuyBar")) :: RemoteFunction?,
		equipBag = (remotes and remotes:FindFirstChild("EquipBag")) :: RemoteFunction?,
		pausedByOther = false,
		lastStartAttempt = 0,
		lastBagCheck = 0,
		statusText = "ปิดอยู่",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoTrain)

	return self
end

function AutoTrain:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoTrain:getCharParts(): (Model?, Humanoid?, BasePart?)
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

function AutoTrain:isTraining(): boolean
	return LocalPlayer:GetAttribute("TrainingBar") ~= nil
end

function AutoTrain:getOre(): number
	local stats = LocalPlayer:FindFirstChild("Stats")
	local ore = stats and stats:FindFirstChild("Ore")
	if ore and ore:IsA("NumberValue") then
		return ore.Value
	end
	return 0
end

function AutoTrain:getOwnedBags(): { [number]: boolean }
	local owned: { [number]: boolean } = { [1] = true }
	local attr = LocalPlayer:GetAttribute("OwnedBags")
	if typeof(attr) == "string" then
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, attr)
		if ok and type(decoded) == "table" then
			for _, v in pairs(decoded) do
				if type(v) == "number" then
					owned[v] = true
				end
			end
			return owned
		end
	end
	local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	for i = 1, tier do
		owned[i] = true
	end
	return owned
end

function AutoTrain:getBoostRemaining(): number
	local untilTs = LocalPlayer:GetAttribute("TrainBoostUntil")
	if typeof(untilTs) == "number" then
		return math.max(0, untilTs - workspace:GetServerTimeNow())
	end
	return 0
end

function AutoTrain:findMyPunchBag(): (Model?, BasePart?)
	local _, _, hrp = self:getCharParts()
	local myUid = LocalPlayer.UserId
	local ships = workspace:FindFirstChild("Ships")
	local myShip = ships and ships:FindFirstChild(tostring(myUid))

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

	-- Fallback: nearest PunchBag that does not belong to another player's ship
	local bestBag: Model? = nil
	local bestBase: BasePart? = nil
	local bestDist = math.huge
	for _, bag in ipairs(CollectionService:GetTagged("PunchBag")) do
		if bag:IsA("Model") then
			local onOtherShip = false
			if ships and bag:IsDescendantOf(ships) then
				local cur: Instance? = bag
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
					local d = if hrp then (base.Position - hrp.Position).Magnitude else 0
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

function AutoTrain:walkToBag(base: BasePart): boolean
	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		return false
	end

	local targetPos = base.Position
	if self.trainConfig and self.trainConfig.PickStandPoint and self.trainConfig.StandCFrame then
		local okStand, standCF = pcall(function()
			local pt = self.trainConfig.PickStandPoint(base, hrp.Position, nil)
			return self.trainConfig.StandCFrame(base, pt, hrp.Size.Y * 0.5)
		end)
		if okStand and typeof(standCF) == "CFrame" then
			targetPos = standCF.Position
		end
	end

	if (hrp.Position - targetPos).Magnitude <= 6 then
		return true
	end

	self:setStatus("กำลังเดินไปกระสอบซ้อม...")
	local path = PathfindingService:CreatePath({
		AgentRadius = 2.5,
		AgentHeight = 5.5,
		AgentCanJump = true,
		WaypointSpacing = 4,
	})
	local ok = pcall(function()
		path:ComputeAsync(hrp.Position, targetPos)
	end)

	local waypoints = if ok and path.Status == Enum.PathStatus.Success then path:GetWaypoints() else nil
	if not waypoints or #waypoints < 2 then
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while self.running and (os.clock() - t0) < 6 do
			_, hum, hrp = self:getCharParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= 6 then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.12)
		end
		return hrp ~= nil and (hrp.Position - targetPos).Magnitude <= 8
	end

	for i = 2, #waypoints do
		if not self.running then
			return false
		end
		_, hum, hrp = self:getCharParts()
		if not hum or not hrp then
			return false
		end
		if (hrp.Position - targetPos).Magnitude <= 6 then
			hum:MoveTo(hrp.Position)
			return true
		end
		local wp = waypoints[i]
		if wp.Action == Enum.PathWaypointAction.Jump and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
		hum:MoveTo(wp.Position)
		local wpT0 = os.clock()
		while self.running and (os.clock() - wpT0) < 3.0 do
			_, hum, hrp = self:getCharParts()
			if not hum or not hrp then
				return false
			end
			local dx = wp.Position.X - hrp.Position.X
			local dz = wp.Position.Z - hrp.Position.Z
			if math.sqrt(dx * dx + dz * dz) <= 3.5 then
				break
			end
			task.wait(0.1)
		end
	end

	_, hum, hrp = self:getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= 8
	end
	return false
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

	local bars = self.trainConfig and self.trainConfig.Bars
	if type(bars) ~= "table" then
		return
	end

	local curTier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local owned = self:getOwnedBags()
	local ore = self:getOre()

	-- Equip highest owned bag first
	for i = #bars, curTier + 1, -1 do
		if owned[i] and self.equipBag then
			local ok, res = pcall(function()
				return (self.equipBag :: RemoteFunction):InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				self:setStatus("สวมกระสอบ: " .. tostring(bars[i].Name))
				return
			end
		end
	end

	-- Buy next affordable higher bag
	for i = #bars, curTier + 1, -1 do
		local bar = bars[i]
		if not owned[i] and type(bar.Cost) == "number" and ore >= bar.Cost and self.buyBar then
			local ok, res = pcall(function()
				return (self.buyBar :: RemoteFunction):InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				self:setStatus("ซื้อกระสอบใหม่: " .. tostring(bar.Name))
				return
			end
		end
	end
end

function AutoTrain:stopTrainingNow()
	if self.trainStop then
		pcall(function()
			(self.trainStop :: RemoteEvent):FireServer()
		end)
	end
end

function AutoTrain:stepLoop()
	if not self.config.ENABLED then
		task.wait(0.4)
		return
	end

	if self.pausedByOther then
		self:setStatus("พักชั่วคราว (กำลังเก็บ Roll)")
		task.wait(0.25)
		return
	end

	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	self:tryUpgradeBag()

	if self:isTraining() then
		local boostRem = self:getBoostRemaining()
		if boostRem > 0 then
			self:setStatus(string.format("กำลังซ้อมอัตโนมัติ ⚡ (Boost %.0fs)", boostRem))
		else
			self:setStatus("กำลังซ้อมอัตโนมัติ ✓")
		end
		task.wait(0.5)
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
			task.wait(0.6)
			return
		end
	end

	local now = os.clock()
	if self.trainStart and (now - self.lastStartAttempt) >= self.config.RETRY_INTERVAL then
		self.lastStartAttempt = now
		self:setStatus("เริ่มซ้อมที่กระสอบ...")
		pcall(function()
			(self.trainStart :: RemoteEvent):FireServer(bag)
		end)
	end
	task.wait(0.35)
end

function AutoTrain:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		self:setStatus("ปิดอยู่")
	else
		self:setStatus("กำลังเชื่อมต่อกระสอบซ้อม...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoTrain:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoTrain:mountTab(page: Frame, palette: any, onStateChanged: () -> ())
	self.onChangeCallback = onStateChanged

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
		Text = "Bag: Leather Bag · Ore: 0",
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
		TextSize = 13,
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

	local subRow = make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, subRow)

	local boostBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, subRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, boostBtn)

	local upgradeBagBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, subRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, upgradeBagBtn)

	local actRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, actRow)

	local walkBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.5, -3, 1, 0),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "เดินไปกระสอบ",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, walkBtn)

	local stopBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.5, -3, 1, 0),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "หยุดซ้อมตอนนี้",
		TextSize = 11,
		TextColor3 = palette.Warn,
	}, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, stopBtn)

	make("TextLabel", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "เชื่อมต่อกระสอบซ้อมบนยานอัตโนมัติ (ใช้ลูปชกจริงของ TrainClient ไม่สแปม Remote)",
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
			if bag and base then
				if self:walkToBag(base) and self.trainStart then
					pcall(function()
						(self.trainStart :: RemoteEvent):FireServer(bag)
					end)
				end
			end
		end)
	end))
	table.insert(self.connections, stopBtn.Activated:Connect(function()
		self:setEnabled(false)
		self:stopTrainingNow()
	end))

	return function()
		local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
		local bars = self.trainConfig and self.trainConfig.Bars
		local bar = bars and bars[math.clamp(tier, 1, #bars)]
		local barName = if bar then tostring(bar.Name) else ("Tier " .. tostring(tier))
		local pwrRep = if bar and bar.PowerPerRep then fmtNum(bar.PowerPerRep) else "?"
		bagInfoLbl.Text = string.format("Bag #%d %s (+%s/rep) · Ore: %s", tier, barName, pwrRep, fmtNum(self:getOre()))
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

		boostBtn.BackgroundColor3 = if self.config.AUTO_CLAIM_BOOST then palette.AccentDim else palette.BtnAlt
		boostBtn.Text = if self.config.AUTO_CLAIM_BOOST then "เก็บ Boost: เปิด" else "เก็บ Boost: ปิด"
		upgradeBagBtn.BackgroundColor3 = if self.config.AUTO_UPGRADE_BAG then palette.AccentDim else palette.BtnAlt
		upgradeBagBtn.Text = if self.config.AUTO_UPGRADE_BAG then "ซื้อกระสอบ: เปิด" else "ซื้อกระสอบ: ปิด"
	end
end

function AutoTrain:start()
	if self.running then
		return
	end
	self.running = true

	if self.trainBoostOffer and self.trainBoostClaim then
		table.insert(self.connections, self.trainBoostOffer.OnClientEvent:Connect(function(offer: any)
			if not self.running or not self.config.AUTO_CLAIM_BOOST then
				return
			end
			if type(offer) == "table" and offer.Id ~= nil then
				task.delay(0.35 + math.random() * 0.30, function()
					if self.running and self.config.AUTO_CLAIM_BOOST and self.trainBoostClaim then
						pcall(function()
							(self.trainBoostClaim :: RemoteEvent):FireServer(offer.Id)
						end)
					end
				end)
			end
		end))
	end

	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("TrainingBar"):Connect(function()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("BarTier"):Connect(function()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))

	self.loopThread = task.spawn(function()
		while self.running do
			self:stepLoop()
		end
	end)
end

function AutoTrain:destroy()
	self.running = false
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
