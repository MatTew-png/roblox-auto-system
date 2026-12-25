--!strict
--[[
	AutoRoll & Smart Trait Sniper Module v3.0 (Orchestrator-aware)
	- Watches Core Reactor RollState ("Rolling" / "Held") on LocalPlayer
	- Claims Orchestrator PRIORITY.ROLL briefly to walk to CollectPrompt & collect, then releases immediately
	- Smart Trait Sniper: rolls Remotes.TraitAction:InvokeServer("Roll") and AUTO-STOPS immediately
	  when the equipped weapon hits a target Band (Band 4: VoidHeart/Ruin/Brawler/Kingslayer/Juggernaut, or Band 3+)!
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoRoll = {}
AutoRoll.__index = AutoRoll

export type Config = {
	ENABLED: boolean,
	AUTO_TRAIT_ROLL: boolean,
	TRAIT_STOP_BAND: number, -- 4 = Band 4 only (VoidHeart/Ruin/Brawler/Kingslayer/Juggernaut), 3 = Band 3+
	COLLECT_COOLDOWN: number,
	TRAIT_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	AUTO_TRAIT_ROLL = false,
	TRAIT_STOP_BAND = 4,
	COLLECT_COOLDOWN = 1.2,
	TRAIT_INTERVAL = 0.55,
}

function AutoRoll.new(orchestrator: any, overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		orch = orchestrator,
		config = cfg :: Config,
		rollConfig = Utils.getShared("RollConfig", 5),
		weaponMenu = Utils.getShared("WeaponMenu", 5),
		traitConfig = Utils.getShared("TraitConfig", 5),
		traitAction = Utils.getRemote("TraitAction", 2) :: RemoteFunction?,
		lastCollectAt = 0,
		lastTraitAt = 0,
		collectedCount = 0,
		statusText = "ปิดอยู่",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoRoll)

	return self
end

function AutoRoll:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoRoll:findMyCollectPrompt(): (ProximityPrompt?, Vector3?)
	local myShip = Utils.getMyShip()
	if not myShip then
		return nil, nil
	end
	for _, desc in ipairs(myShip:GetDescendants()) do
		if desc:IsA("ProximityPrompt") and desc.Name == "CollectPrompt" then
			local parent = desc.Parent
			local pos: Vector3? = nil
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

function AutoRoll:collectNow(): boolean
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
	self.collectedCount += 1

	task.wait(0.35)
	self.orch:release("RollCollect")
	self:setStatus(string.format("เก็บผลสุ่มแล้ว (%d ครั้ง)", self.collectedCount))
	return true
end

function AutoRoll:getPitySummary(): string
	local parts: { string } = {}
	local tiers = self.rollConfig and self.rollConfig.Tiers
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

function AutoRoll:getTraitRerolls(): number
	local freeR = tonumber(LocalPlayer:GetAttribute("TraitRerolls")) or 0
	local paidR = tonumber(LocalPlayer:GetAttribute("PaidTraitRerolls")) or 0
	return freeR + paidR
end

function AutoRoll:getCurrentTrait(): (string?, number, string)
	local tc = self.traitConfig
	local curId: string? = nil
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
		local title = if tc.Title then tostring(tc.Title(entry)) else tostring(entry.Name or curId)
		return curId, tonumber(entry.Band) or 0, title
	end
	return curId, 0, curId
end

function AutoRoll:stepLoop()
	if not self.config.ENABLED and not self.config.AUTO_TRAIT_ROLL then
		task.wait(0.4)
		return
	end

	-- 1. Core Reactor Auto-Collect when RollState == "Held"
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

	-- 2. Smart Trait Sniper (Auto-Stops on Target Band!)
	if self.config.AUTO_TRAIT_ROLL and self.traitAction then
		local _, curBand, curName = self:getCurrentTrait()
		if curBand >= self.config.TRAIT_STOP_BAND then
			self.config.AUTO_TRAIT_ROLL = false
			self:setStatus(string.format("🎯 เจอ Trait เป้าหมาย: %s (Band %d) — หยุดอัตโนมัติ!", curName, curBand))
		else
			local rerolls = self:getTraitRerolls()
			if rerolls > 0 and (os.clock() - self.lastTraitAt) >= self.config.TRAIT_INTERVAL then
				self.lastTraitAt = os.clock()
				pcall(function()
					(self.traitAction :: RemoteFunction):InvokeServer("Roll")
				end)
			elseif rerolls <= 0 then
				self.config.AUTO_TRAIT_ROLL = false
				self:setStatus("Trait Reroll หมดแล้ว (ปิดอัตโนมัติ)")
			end
		end
	end

	task.wait(0.28)
end

function AutoRoll:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState and not self.config.AUTO_TRAIT_ROLL then
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoRoll:isEnabled(): boolean
	return self.config.ENABLED or self.config.AUTO_TRAIT_ROLL
end

function AutoRoll:mountTab(page: ScrollingFrame, palette: any, onStateChanged: () -> ())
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
		self.config.TRAIT_STOP_BAND = if self.config.TRAIT_STOP_BAND == 4 then 3 else 4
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
			local entry = self.weaponMenu and self.weaponMenu.ById and self.weaponMenu.ById[resId]
			resName = if entry and entry.Name then tostring(entry.Name) else resId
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
		traitBtn.BackgroundColor3 = if self.config.AUTO_TRAIT_ROLL then palette.Purple else palette.BtnAlt
		traitBtn.Text = string.format("🎯 Trait Sniper (%d): %s", rerolls, if self.config.AUTO_TRAIT_ROLL then "ON" else "OFF")
		bandBtn.Text = if self.config.TRAIT_STOP_BAND == 4 then "หยุดเมื่อ: Band 4" else "หยุดเมื่อ: Band 3+"
	end
end

function AutoRoll:start()
	if self.running then
		return
	end
	self.running = true
	self.loopThread = task.spawn(function()
		while self.running do
			self:stepLoop()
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
