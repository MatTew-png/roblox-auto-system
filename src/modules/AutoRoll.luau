--!strict
--[[
	AutoRoll Module (Destroy Planets for Powers)
	- Watches Core Reactor RollState ("Rolling" / "Held") on LocalPlayer
	- Automatically walks to & collects CollectPrompt on player's own ship when RollState == "Held"
	- Displays live Reactor Level, RollResult, and per-tier Pity counts (RollCount_*)
	- Optional Auto Trait Reroll (OFF by default) via Remotes.TraitAction:InvokeServer("Roll")
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer

local AutoRoll = {}
AutoRoll.__index = AutoRoll

export type Config = {
	ENABLED: boolean,
	AUTO_TRAIT_ROLL: boolean,
	COLLECT_COOLDOWN: number,
	TRAIT_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	AUTO_TRAIT_ROLL = false,
	COLLECT_COOLDOWN = 1.2,
	TRAIT_INTERVAL = 0.85,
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

function AutoRoll.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local shared = ReplicatedStorage:WaitForChild("Shared", 5)
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 5)
	local okRollCfg, rollConfig = pcall(function()
		return shared and require(shared:WaitForChild("RollConfig", 5) :: ModuleScript)
	end)
	local okWm, weaponMenu = pcall(function()
		return shared and require(shared:WaitForChild("WeaponMenu", 5) :: ModuleScript)
	end)

	local self = setmetatable({
		config = cfg :: Config,
		rollConfig = if okRollCfg and type(rollConfig) == "table" then rollConfig else nil,
		weaponMenu = if okWm and type(weaponMenu) == "table" then weaponMenu else nil,
		traitAction = (remotes and remotes:FindFirstChild("TraitAction")) :: RemoteFunction?,
		trainModule = nil :: any,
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

function AutoRoll:getCharParts(): (Model?, Humanoid?, BasePart?)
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

function AutoRoll:findMyCollectPrompt(): (ProximityPrompt?, Vector3?)
	local ships = workspace:FindFirstChild("Ships")
	local myShip = ships and ships:FindFirstChild(tostring(LocalPlayer.UserId))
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

function AutoRoll:walkToPosition(targetPos: Vector3, arriveDist: number): boolean
	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveDist then
		return true
	end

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
		while self.running and (os.clock() - t0) < 5 do
			_, hum, hrp = self:getCharParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveDist then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.1)
		end
		return hrp ~= nil and (hrp.Position - targetPos).Magnitude <= arriveDist + 2
	end

	for i = 2, #waypoints do
		if not self.running then
			return false
		end
		_, hum, hrp = self:getCharParts()
		if not hum or not hrp then
			return false
		end
		if (hrp.Position - targetPos).Magnitude <= arriveDist then
			hum:MoveTo(hrp.Position)
			return true
		end
		local wp = waypoints[i]
		if wp.Action == Enum.PathWaypointAction.Jump and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
		hum:MoveTo(wp.Position)
		local wpT0 = os.clock()
		while self.running and (os.clock() - wpT0) < 2.8 do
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
		return (hrp.Position - targetPos).Magnitude <= arriveDist + 2
	end
	return false
end

function AutoRoll:triggerPrompt(prompt: ProximityPrompt)
	local okFire = pcall(function()
		local fn = (getfenv() :: any).fireproximityprompt
		if type(fn) == "function" then
			fn(prompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire then
		local key = if prompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown then prompt.KeyboardKeyCode else Enum.KeyCode.E
		local hold = math.max(0.14, (prompt.HoldDuration or 0) + 0.20)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(hold)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
end

function AutoRoll:collectNow(): boolean
	local prompt, pos = self:findMyCollectPrompt()
	if not prompt or not pos then
		self:setStatus("ไม่พบเครื่อง Roll บนยาน")
		return false
	end

	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end

	-- Pause AutoTrain briefly if we have to walk away from the PunchBag
	local maxDist = math.max(6, (prompt.MaxActivationDistance or 10) - 1.5)
	local needWalk = (hrp.Position - pos).Magnitude > maxDist
	if needWalk and self.trainModule then
		self.trainModule.pausedByOther = true
		if self.trainModule:isTraining() then
			self.trainModule:stopTrainingNow()
			task.wait(0.15)
		end
	end

	if needWalk then
		self:setStatus("เดินไปเก็บผลสุ่มที่เครื่อง Roll...")
		self:walkToPosition(pos, maxDist)
	end

	self:setStatus("กำลังเก็บอาวุธจากเครื่อง Roll...")
	self:triggerPrompt(prompt)
	self.lastCollectAt = os.clock()
	self.collectedCount += 1

	task.wait(0.35)
	if needWalk and self.trainModule then
		self.trainModule.pausedByOther = false
	end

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

function AutoRoll:stepLoop()
	if not self.config.ENABLED and not self.config.AUTO_TRAIT_ROLL then
		task.wait(0.4)
		return
	end

	-- 1) Core Reactor Auto-Collect when RollState == "Held"
	if self.config.ENABLED then
		local state = LocalPlayer:GetAttribute("RollState")
		if state == "Held" then
			if (os.clock() - self.lastCollectAt) >= self.config.COLLECT_COOLDOWN then
				self:collectNow()
			end
		elseif state == "Rolling" then
			self:setStatus("กำลังสุ่มอาวุธใน Core Reactor...")
		else
			self:setStatus("รอเครื่อง Roll พร้อม (" .. tostring(state or "Idle") .. ")")
		end
	end

	-- 2) Optional Auto Trait Reroll (only when explicitly enabled & rerolls > 0)
	if self.config.AUTO_TRAIT_ROLL and self.traitAction then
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

	task.wait(0.30)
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

function AutoRoll:mountTab(page: Frame, palette: any, onStateChanged: () -> ())
	self.onChangeCallback = onStateChanged

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 68),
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

	local pityLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 22),
		Size = UDim2.new(1, -20, 0, 15),
		Font = Enum.Font.Gotham,
		Text = "Pity: -",
		TextSize = 10,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 41),
		Size = UDim2.new(1, -20, 0, 20),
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

	local row = make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, row)

	local collectBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.48, -3, 1, 0),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "เก็บผลสุ่มตอนนี้",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, row)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, collectBtn)

	local traitBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.52, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, row)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, traitBtn)

	make("TextLabel", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "เก็บอาวุธอัตโนมัติเมื่อเครื่อง Core Reactor สุ่มเสร็จ (RollState = Held) แล้วกลับไปซ้อมต่อให้เอง",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, collectBtn.Activated:Connect(function()
		task.spawn(function()
			self:collectNow()
		end)
	end))
	table.insert(self.connections, traitBtn.Activated:Connect(function()
		self.config.AUTO_TRAIT_ROLL = not self.config.AUTO_TRAIT_ROLL
		onStateChanged()
	end))

	return function()
		local lv = if self.rollConfig and self.rollConfig.Level then self.rollConfig.Level(LocalPlayer) else (tonumber(LocalPlayer:GetAttribute("RollLevel")) or 1)
		local resId = LocalPlayer:GetAttribute("RollResult")
		local resName = "-"
		if typeof(resId) == "string" and #resId > 0 then
			local entry = self.weaponMenu and self.weaponMenu.ById and self.weaponMenu.ById[resId]
			resName = if entry and entry.Name then tostring(entry.Name) else resId
		end
		metaLbl.Text = string.format("Reactor Lv.%d · State: %s · Last: %s", lv, tostring(LocalPlayer:GetAttribute("RollState") or "Idle"), resName)
		pityLbl.Text = self:getPitySummary()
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
		traitBtn.BackgroundColor3 = if self.config.AUTO_TRAIT_ROLL then palette.AccentDim else palette.BtnAlt
		traitBtn.Text = string.format("Trait Roll (%d): %s", rerolls, if self.config.AUTO_TRAIT_ROLL then "ON" else "OFF")
	end
end

function AutoRoll:start()
	if self.running then
		return
	end
	self.running = true

	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("RollState"):Connect(function()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("RollResult"):Connect(function()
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

function AutoRoll:destroy()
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

return AutoRoll
