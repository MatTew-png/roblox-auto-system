--!strict
--[[
	AutoEvents Module (Destroy Planets for Powers)
	- Live Raid Boss (:00, 15m) & Candy Crash (:15, 2m) countdowns & Gear/Stone status
	- Auto Raid (Priority 100): Travels to Raid planet, targets Shield Drones (>= 3 hits guarantees loot!),
	  attacks boss with combat suite, equips Lucky ("Echo") stone before opening RaidChest!
	- Auto Candy Crash (Priority 80): Rapid planet kill + Dash Punch loop during the 2-minute SugarRush window.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoEvents = {}
AutoEvents.__index = AutoEvents

export type Config = {
	AUTO_RAID: boolean,
	AUTO_RAID_CHEST: boolean,
	AUTO_CANDY: boolean,
}

local DEFAULT_CONFIG: Config = {
	AUTO_RAID = false,
	AUTO_RAID_CHEST = true,
	AUTO_CANDY = false,
}

function AutoEvents.new(orchestrator: any, combatModule: any, overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		orch = orchestrator,
		combat = combatModule,
		config = cfg :: Config,
		raidConfig = Utils.getShared("RaidConfig", 5),
		equipConfig = Utils.getShared("EquipConfig", 5),
		raidChest = Utils.getRemote("RaidChest", 2) :: RemoteEvent?,
		shipTravel = Utils.getRemote("ShipTravel", 3) :: RemoteFunction?,

		lastTravelAt = 0,
		lastChestAt = 0,
		raidReturnPlanet = nil :: string?,
		statusText = "ปิดอยู่",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoEvents)

	return self
end

function AutoEvents:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoEvents:findRaidTarget(): (Vector3?, boolean)
	-- Priority 1: Shield Drones (3 hits = guaranteed Raid loot eligibility!)
	local raidFx = workspace:FindFirstChild("RaidFx")
	local drones = raidFx and raidFx:FindFirstChild("Drones")
	local _, _, hrp = Utils.getCharParts()

	if drones then
		local bestPos: Vector3? = nil
		local bestDist = math.huge
		for _, desc in ipairs(drones:GetDescendants()) do
			if desc:IsA("BasePart") and (CollectionService:HasTag(desc, "RaidDrone") or desc.Name == "Core") then
				local d = if hrp then (desc.Position - hrp.Position).Magnitude else 0
				if d < bestDist then
					bestDist = d
					bestPos = desc.Position
				end
			end
		end
		if bestPos then
			return bestPos, true
		end
	end

	-- Priority 2: Raid Planet surface
	local planets = workspace:FindFirstChild("Planets")
	local raidId = (self.raidConfig and self.raidConfig.PlanetId) or "Raid"
	local raidPlanet = planets and planets:FindFirstChild(raidId)
	if raidPlanet then
		local center = raidPlanet:GetAttribute("Center")
		local radius = raidPlanet:GetAttribute("RadiusStuds")
		if typeof(center) == "Vector3" and type(radius) == "number" then
			return self.combat:computeHitPoint(center, radius), false
		end
	end

	if self.raidConfig and self.raidConfig.Center and self.raidConfig.Radius then
		local ok, c, r = pcall(function()
			return self.raidConfig.Center(), self.raidConfig.Radius()
		end)
		if ok and typeof(c) == "Vector3" and type(r) == "number" then
			return self.combat:computeHitPoint(c, r), false
		end
	end

	return nil, false
end

function AutoEvents:getGearSummary(): string
	local ec = self.equipConfig
	if not ec or type(ec.Rarities) ~= "table" then
		return "Raid Gear: -"
	end
	local function rLabel(slotId: string): string
		local lv = tonumber(LocalPlayer:GetAttribute("Gear_" .. slotId)) or 0
		if lv <= 0 or not ec.Rarities[lv] then
			return "-"
		end
		return string.sub(tostring(ec.Rarities[lv].Name), 1, 3)
	end
	local ownedStones = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Stones"))
	local stoneCnt = 0
	for _ in pairs(ownedStones) do
		stoneCnt += 1
	end
	return string.format("Gear H:%s E:%s G:%s · Stones: %d/3", rLabel("Helmet"), rLabel("Engine"), rLabel("Gauntlet"), stoneCnt)
end

function AutoEvents:tryOpenRaidChest(): boolean
	if not self.config.AUTO_RAID_CHEST or not self.raidChest then
		return false
	end
	if LocalPlayer:GetAttribute("RaidChest") ~= true then
		return false
	end
	local now = os.clock()
	if (now - self.lastChestAt) < 3.0 then
		return false
	end
	self.lastChestAt = now
	-- Equip Lucky ("Echo") stone before opening Raid Chest for double rarity roll!
	self.orch:equipStoneFor("Raid")
	task.wait(0.25)
	pcall(function()
		(self.raidChest :: RemoteEvent):FireServer("Open")
	end)
	self:setStatus("เปิดกล่อง Raid Chest อัตโนมัติ (Lucky Stone) ✓")
	return true
end

function AutoEvents:stepLoop()
	-- Always check RaidChest even when Raid just ended
	self:tryOpenRaidChest()

	if not self.config.AUTO_RAID and not self.config.AUTO_CANDY then
		self.orch:release("Raid")
		self.orch:release("CandyCrash")
		task.wait(0.5)
		return
	end

	-- 1. Priority 100: Active Raid Boss (:00)
	if self.config.AUTO_RAID and self.orch:isRaidActive() then
		if self.orch:claim("Raid", self.orch.PRIORITY.RAID) then
			self.orch:equipStoneFor("Raid")
			local raidId = (self.raidConfig and self.raidConfig.PlanetId) or "Raid"
			local curPid = self.orch:getCurrentPlanetId()

			if curPid ~= raidId and self.shipTravel then
				if curPid and curPid ~= raidId then
					self.raidReturnPlanet = curPid
				end
				if (os.clock() - self.lastTravelAt) >= 4.0 then
					self.lastTravelAt = os.clock()
					self:setStatus("กำลังวาร์ปไป Raid Boss (Rogue World)...")
					pcall(function()
						(self.shipTravel :: RemoteFunction):InvokeServer(raidId)
					end)
					task.wait(1.2)
					return
				end
			end

			local hitPos, isDrone = self:findRaidTarget()
			if hitPos then
				self.combat:fireCombatSuite(raidId, hitPos)
				local rs = self.orch:getRaidState()
				local phase = if rs then tostring(rs:GetAttribute("PhaseId") or "Active") else "Active"
				if isDrone then
					self:setStatus("⚔️ Raid: ยิง Shield Drone (" .. phase .. ")!")
				else
					self:setStatus("⚔️ Raid Boss: กำลังโจมตี (" .. phase .. ")")
				end
			else
				self:setStatus("⚔️ Raid: รอเป้าหมายโหลด...")
			end
			task.wait(0.22)
			return
		end
	else
		if self.orch.activeOwner == "Raid" then
			self.orch:release("Raid")
			-- Return ship to previous planet after Raid ends
			if self.raidReturnPlanet and self.shipTravel then
				local retId = self.raidReturnPlanet
				self.raidReturnPlanet = nil
				pcall(function()
					(self.shipTravel :: RemoteFunction):InvokeServer(retId)
				end)
			end
		end
	end

	-- 2. Priority 80: Active Candy Crash (:15, 2m)
	if self.config.AUTO_CANDY and self.orch:isCandyActive() then
		if self.orch:claim("CandyCrash", self.orch.PRIORITY.CANDY) then
			self.orch:equipStoneFor("Combat")
			local curPid = self.orch:getCurrentPlanetId()
			local planetObj, pid, center, radius = self.combat:findLoadedPlanet(curPid)
			if planetObj and pid and center and radius then
				local hitPos = self.combat:computeHitPoint(center, radius)
				self.combat:fireCombatSuite(pid, hitPos)
				self:setStatus("🍬 Candy Crash: ฟาร์มดาวด่วน (" .. pid .. ")")
			else
				self:setStatus("🍬 Candy Crash: รอดาวเกิดใหม่...")
			end
			task.wait(0.22)
			return
		end
	else
		self.orch:release("CandyCrash")
	end

	-- Idle countdown status
	local rOn, rSec = self.orch:getRaidCountdown()
	local cOn, cSec = self.orch:getCandyCountdown()
	self:setStatus(string.format(
		"รออีเวนต์ · Raid %s · Candy %s",
		if rOn then "NOW" else Utils.fmtTime(rSec),
		if cOn then "NOW" else Utils.fmtTime(cSec)
	))
	task.wait(0.6)
end

function AutoEvents:setEnabled(nextState: boolean)
	self.config.AUTO_RAID = nextState
	self.config.AUTO_CANDY = nextState
	if not nextState then
		self.orch:release("Raid")
		self.orch:release("CandyCrash")
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoEvents:isEnabled(): boolean
	return self.config.AUTO_RAID or self.config.AUTO_CANDY
end

function AutoEvents:mountTab(page: ScrollingFrame, palette: any, onStateChanged: () -> ())
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 72),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local clockLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 5),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Raid (:00): --:-- · Candy (:15): --:--",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local gearLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 23),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.Gotham,
		Text = "Gear: - · Stones: 0/3",
		TextSize = 10,
		TextColor3 = palette.TextSub,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 44),
		Size = UDim2.new(1, -20, 0, 20),
		Font = Enum.Font.GothamBold,
		Text = self.statusText,
		TextSize = 12,
		TextColor3 = palette.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local raidBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 36),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, raidBtn)
	local raidStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.2 }, raidBtn)

	local candyBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 34),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, candyBtn)

	local chestBtn = make("TextButton", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, chestBtn)

	make("TextLabel", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "Raid (:00) วาร์ปเข้าตี Shield Drone ≥ 3 ทีการันตีสิทธิ์รับกล่อง + สลับ Lucky Stone เปิดกล่องอัตโนมัติ แล้ววาร์ปกลับดาวเดิม",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, raidBtn.Activated:Connect(function()
		self.config.AUTO_RAID = not self.config.AUTO_RAID
		if not self.config.AUTO_RAID then
			self.orch:release("Raid")
		end
		onStateChanged()
	end))
	table.insert(self.connections, candyBtn.Activated:Connect(function()
		self.config.AUTO_CANDY = not self.config.AUTO_CANDY
		if not self.config.AUTO_CANDY then
			self.orch:release("CandyCrash")
		end
		onStateChanged()
	end))
	table.insert(self.connections, chestBtn.Activated:Connect(function()
		self.config.AUTO_RAID_CHEST = not self.config.AUTO_RAID_CHEST
		onStateChanged()
	end))

	return function()
		local rOn, rSec = self.orch:getRaidCountdown()
		local cOn, cSec = self.orch:getCandyCountdown()
		clockLbl.Text = string.format(
			"Raid (:00): %s · Candy (:15): %s",
			if rOn then ("ACTIVE " .. Utils.fmtTime(rSec)) else Utils.fmtTime(rSec),
			if cOn then ("ACTIVE " .. Utils.fmtTime(cSec)) else Utils.fmtTime(cSec)
		)
		gearLbl.Text = self:getGearSummary()
		statusLbl.Text = self.statusText

		if self.config.AUTO_RAID then
			raidBtn.BackgroundColor3 = palette.On
			raidStroke.Color = palette.OnBright
			raidBtn.Text = "● Auto Raid Boss (:00): เปิดใช้งาน"
		else
			raidBtn.BackgroundColor3 = palette.Off
			raidStroke.Color = palette.OffBright
			raidBtn.Text = "○ Auto Raid Boss (:00): ปิดอยู่"
		end

		candyBtn.BackgroundColor3 = if self.config.AUTO_CANDY then palette.On else palette.Off
		candyBtn.Text = if self.config.AUTO_CANDY then "● Auto Candy Crash (:15): เปิดใช้งาน" else "○ Auto Candy Crash (:15): ปิดอยู่"

		chestBtn.BackgroundColor3 = if self.config.AUTO_RAID_CHEST then palette.AccentDim else palette.BtnAlt
		chestBtn.Text = if self.config.AUTO_RAID_CHEST then "เปิด Raid Chest อัตโนมัติ (+Lucky Stone): เปิด" else "เปิด Raid Chest อัตโนมัติ: ปิด"
	end
end

function AutoEvents:start()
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

function AutoEvents:destroy()
	self.running = false
	self.orch:release("Raid")
	self.orch:release("CandyCrash")
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoEvents
