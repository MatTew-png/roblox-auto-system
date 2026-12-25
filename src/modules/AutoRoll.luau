--[[
	AutoRoll & Smart Trait Sniper Module v3.1 — Executor-Safe & Non-Blocking
	- Watches Core Reactor RollState ("Rolling" / "Held") on LocalPlayer
	- Claims Orchestrator PRIORITY.ROLL briefly to walk to CollectPrompt & collect, then releases immediately
	- Smart Trait Sniper: rolls Remotes.TraitAction("Roll") and AUTO-STOPS immediately on target Band (4 or 3+)!
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoRoll = {}
AutoRoll.__index = AutoRoll

local DEFAULT_CONFIG = {
	ENABLED = false,
	AUTO_TRAIT_ROLL = false,
	TRAIT_STOP_BAND = 4,
	COLLECT_COOLDOWN = 1.2,
	TRAIT_INTERVAL = 0.55,
}

function AutoRoll.new(orchestrator, overrides)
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
		lastCollectAt = 0,
		lastTraitAt = 0,
		collectedCount = 0,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoRoll)
end

function AutoRoll:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoRoll:findMyCollectPrompt()
	local myShip = Utils.getMyShip()
	if not myShip then
		return nil, nil
	end
	for _, desc in ipairs(myShip:GetDescendants()) do
		if desc:IsA("ProximityPrompt") and desc.Name == "CollectPrompt" then
			local parent = desc.Parent
			local pos = nil
			if parent and parent:IsA("BasePart") then
				pos = parent.Position
			elseif parent and parent:IsA("Attachment") then
				pos = parent.WorldPosition
			end
			return desc, pos
		end
	end
	return nil, nil
end

function AutoRoll:collectNow()
	local prompt, pos = self:findMyCollectPrompt()
	if not prompt or not pos then
		self:setStatus("ไม่พบเครื่อง Roll บนยาน")
		return false
	end

	local _, _, hrp = Utils.getCharParts()
	if not hrp then
		return false
	end

	if not self.orch:claim("RollCollect", self.orch.PRIORITY.ROLL) then
		return false
	end

	local maxDist = math.max(6, (prompt.MaxActivationDistance or 10) - 1.5)
	if (hrp.Position - pos).Magnitude > maxDist then
		self:setStatus("เดินไปเก็บอาวุธที่ Core Reactor...")
		Utils.walkToPosition(pos, maxDist, function()
			return self.running
		end)
	end

	self:setStatus("กำลังเก็บผลสุ่ม...")
	Utils.triggerPrompt(prompt)
	self.lastCollectAt = os.clock()
	self.collectedCount = self.collectedCount + 1

	task.wait(0.35)
	self.orch:release("RollCollect")
	self:setStatus(string.format("เก็บผลสุ่มแล้ว (%d ครั้ง)", self.collectedCount))
	return true
end

function AutoRoll:getPitySummary()
	local parts = {}
	local rollConfig = Utils.getShared("RollConfig")
	local tiers = rollConfig and rollConfig.Tiers
	if type(tiers) == "table" then
		for _, t in ipairs(tiers) do
			local cnt = tonumber(LocalPlayer:GetAttribute("RollCount_" .. tostring(t.Id))) or 0
			if cnt > 0 and (t.Order or 0) >= 3 then
				table.insert(parts, string.format("%s:%d", string.sub(tostring(t.Id), 1, 3), cnt))
			end
		end
	end
	if #parts == 0 then
		return "Pity: -"
	end
	return "Pity " .. table.concat(parts, " · ")
end

function AutoRoll:getTraitRerolls()
	local freeR = tonumber(LocalPlayer:GetAttribute("TraitRerolls")) or 0
	local paidR = tonumber(LocalPlayer:GetAttribute("PaidTraitRerolls")) or 0
	return freeR + paidR
end

function AutoRoll:getCurrentTrait()
	local tc = Utils.getShared("TraitConfig")
	local curId = nil
	if tc and type(tc.Of) == "function" then
		local ok, tid = pcall(tc.Of, LocalPlayer)
		if ok and type(tid) == "string" then
			curId = tid
		end
	end
	if not curId then
		local w = tostring(LocalPlayer:GetAttribute("Weapon") or "Fist")
		local attr = LocalPlayer:GetAttribute("Trait_" .. w)
		if type(attr) == "string" then
			curId = attr
		end
	end
	if not curId then
		return nil, 0, "None"
	end
	local entry = tc and tc.ById and tc.ById[curId]
	if type(entry) == "table" then
		local title = (tc.Title and tostring(tc.Title(entry))) or tostring(entry.Name or curId)
		return curId, tonumber(entry.Band) or 0, title
	end
	return curId, 0, curId
end

function AutoRoll:stepLoop()
	if not self.config.ENABLED and not self.config.AUTO_TRAIT_ROLL then
		task.wait(0.4)
		return
	end

	if self.config.ENABLED then
		local state = LocalPlayer:GetAttribute("RollState")
		if state == "Held" then
			if (os.clock() - self.lastCollectAt) >= self.config.COLLECT_COOLDOWN and self.orch:canRun("RollCollect", self.orch.PRIORITY.ROLL) then
				self:collectNow()
			end
		elseif state == "Rolling" then
			self:setStatus("กำลังสุ่มอาวุธใน Core Reactor...")
		else
			self:setStatus("รอเครื่อง Roll พร้อม (" .. tostring(state or "Idle") .. ")")
		end
	end

	local traitAction = Utils.getRemote("TraitAction")
	if self.config.AUTO_TRAIT_ROLL and traitAction then
		local _, curBand, curName = self:getCurrentTrait()
		if curBand >= self.config.TRAIT_STOP_BAND then
			self.config.AUTO_TRAIT_ROLL = false
			self:setStatus(string.format("🎯 เจอ Trait เป้าหมาย: %s (Band %d) — หยุดอัตโนมัติ!", curName, curBand))
		else
			local rerolls = self:getTraitRerolls()
			if rerolls > 0 and (os.clock() - self.lastTraitAt) >= self.config.TRAIT_INTERVAL then
				self.lastTraitAt = os.clock()
				pcall(function()
					traitAction:InvokeServer("Roll")
				end)
			elseif rerolls <= 0 then
				self.config.AUTO_TRAIT_ROLL = false
				self:setStatus("Trait Reroll หมดแล้ว (ปิดอัตโนมัติ)")
			end
		end
	end

	task.wait(0.28)
end

function AutoRoll:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState and not self.config.AUTO_TRAIT_ROLL then
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoRoll:isEnabled()
	return self.config.ENABLED or self.config.AUTO_TRAIT_ROLL
end

function AutoRoll:mountTab(page, palette, onStateChanged)
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local metaLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 5),
		Size = UDim2.new(1, -20, 0, 15),
		Font = Enum.Font.GothamBold,
		Text = "Reactor Lv.1 · Last: -",
		TextSize = 11,
		TextColor3 = palette.TextSub,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local traitLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 22),
		Size = UDim2.new(1, -20, 0, 15),
		Font = Enum.Font.Gotham,
		Text = "Trait: None · Pity: -",
		TextSize = 10,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 44),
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

	local r1 = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r1)
	local traitBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.56, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, traitBtn)
	local bandBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.44, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.Gold }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, bandBtn)

	local collectBtn = make("TextButton", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "🎲 เก็บผลสุ่ม Core Reactor ตอนนี้",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, collectBtn)

	make("TextLabel", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "Smart Trait Sniper จะสุ่มให้และหยุดทันทีเมื่อเจอ Band เป้าหมาย (Band 4: Void Heart / Ruin / Brawler / Kingslayer / Juggernaut)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, traitBtn.Activated:Connect(function()
		self.config.AUTO_TRAIT_ROLL = not self.config.AUTO_TRAIT_ROLL
		onStateChanged()
	end))
	table.insert(self.connections, bandBtn.Activated:Connect(function()
		self.config.TRAIT_STOP_BAND = (self.config.TRAIT_STOP_BAND == 4) and 3 or 4
		onStateChanged()
	end))
	table.insert(self.connections, collectBtn.Activated:Connect(function()
		task.spawn(function()
			self:collectNow()
		end)
	end))

	return function()
		local lv = self.orch:getReactorLevel()
		local resId = LocalPlayer:GetAttribute("RollResult")
		local resName = "-"
		if typeof(resId) == "string" and #resId > 0 then
			local weaponMenu = Utils.getShared("WeaponMenu")
			local entry = weaponMenu and weaponMenu.ById and weaponMenu.ById[resId]
			resName = (entry and entry.Name) and tostring(entry.Name) or resId
		end
		local _, curBand, curTrait = self:getCurrentTrait()
		metaLbl.Text = string.format("Reactor Lv.%d/9 · State: %s · Last: %s", lv, tostring(LocalPlayer:GetAttribute("RollState") or "Idle"), resName)
		traitLbl.Text = string.format("Trait: %s (B%d) · %s", curTrait, curBand, self:getPitySummary())
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Roll Collect: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Roll Collect: ปิดอยู่"
		end

		local rerolls = self:getTraitRerolls()
		traitBtn.BackgroundColor3 = self.config.AUTO_TRAIT_ROLL and palette.Purple or palette.BtnAlt
		traitBtn.Text = string.format("🎯 Trait Sniper (%d): %s", rerolls, self.config.AUTO_TRAIT_ROLL and "ON" or "OFF")
		bandBtn.Text = (self.config.TRAIT_STOP_BAND == 4) and "หยุดเมื่อ: Band 4" or "หยุดเมื่อ: Band 3+"
	end
end

function AutoRoll:start()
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
				warn("[AutoRoll] " .. tostring(err))
				task.wait(1)
			end
		end
	end)
end

function AutoRoll:destroy()
	self.running = false
	self.orch:release("RollCollect")
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoRoll
