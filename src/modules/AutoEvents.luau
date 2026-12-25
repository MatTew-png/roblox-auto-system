--[[
	AutoEvents Module v3.4 — Raid (:00) + Candy Crash (:15) Step-Down Rotation Ring
	- Auto Raid (Priority 100): Travels to Raid planet, hovers at Shield Drones (>= 3 hits),
	  attacks boss with full skill suite, equips Lucky ("Echo") stone before opening RaidChest, returns after!
	- Auto Candy Crash (Priority 80): Rotates through Step-Down Ring (highestUnlocked - 2 down 6 planets,
	  e.g. at Planet 10 -> loops 8 -> 7 -> 6 -> 5 -> 4 -> 3 -> 8 so Planet 8 regrows in ~10s with ZERO downtime!).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoEvents = {}
AutoEvents.__index = AutoEvents

local DEFAULT_CONFIG = {
	AUTO_RAID = false,
	AUTO_RAID_CHEST = true,
	AUTO_CANDY = false,
	SNOW_FAST_MODE = true, -- Snow Blast: easy planets #1..#10 + M1 ONLY (no slow skills!)
}

function AutoEvents.new(orchestrator, combatModule, overrides)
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
		combat = combatModule,
		config = cfg,
		lastTravelAt = 0,
		lastChestAt = 0,
		raidReturnPlanet = nil,
		candyReturnPlanet = nil,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoEvents)
end

function AutoEvents:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoEvents:findRaidTarget()
	local raidFx = workspace:FindFirstChild("RaidFx")
	local drones = raidFx and raidFx:FindFirstChild("Drones")
	local _, _, hrp = Utils.getCharParts()

	if drones then
		local bestPos = nil
		local bestDist = math.huge
		for _, desc in ipairs(drones:GetDescendants()) do
			if desc:IsA("BasePart") and (CollectionService:HasTag(desc, "RaidDrone") or desc.Name == "Core") then
				local d = hrp and (desc.Position - hrp.Position).Magnitude or 0
				if d < bestDist then
					bestDist = d
					bestPos = desc.Position
				end
			end
		end
		if bestPos then
			local outDir = hrp and (hrp.Position - bestPos) or Vector3.new(0, 0.3, 1)
			local unitOut = outDir.Magnitude > 1 and outDir.Unit or Vector3.new(0, 0.3, 1).Unit
			Utils.hoverAtTarget(bestPos + unitOut * 22, bestPos)
			return bestPos, true
		end
	end

	local raidConfig = Utils.getShared("RaidConfig")
	local planets = workspace:FindFirstChild("Planets")
	local raidId = (raidConfig and raidConfig.PlanetId) or "Raid"
	local raidPlanet = planets and planets:FindFirstChild(raidId)
	if raidPlanet then
		local center = raidPlanet:GetAttribute("Center")
		local radius = raidPlanet:GetAttribute("RadiusStuds")
		if typeof(center) == "Vector3" and type(radius) == "number" then
			local hitPos, approachDir = self.combat:raycastPlanetRock(center, radius, true)
			self.combat:positionAtRock(center, radius, hitPos, approachDir)
			return hitPos, false
		end
	end

	if raidConfig and raidConfig.Center and raidConfig.Radius then
		local ok, c, r = pcall(function()
			return raidConfig.Center(), raidConfig.Radius()
		end)
		if ok and typeof(c) == "Vector3" and type(r) == "number" then
			local hitPos, approachDir = self.combat:raycastPlanetRock(c, r, true)
			self.combat:positionAtRock(c, r, hitPos, approachDir)
			return hitPos, false
		end
	end

	return nil, false
end

function AutoEvents:getGearSummary()
	local ec = Utils.getShared("EquipConfig")
	if not ec or type(ec.Rarities) ~= "table" then
		return "Raid Gear: -"
	end
	local function rLabel(slotId)
		local lv = tonumber(LocalPlayer:GetAttribute("Gear_" .. slotId)) or 0
		if lv <= 0 or not ec.Rarities[lv] then
			return "-"
		end
		return string.sub(tostring(ec.Rarities[lv].Name), 1, 3)
	end
	local ownedStones = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Stones"))
	local stoneCnt = 0
	for _ in pairs(ownedStones) do
		stoneCnt = stoneCnt + 1
	end
	return string.format("Gear H:%s E:%s G:%s · Stones: %d/3", rLabel("Helmet"), rLabel("Engine"), rLabel("Gauntlet"), stoneCnt)
end

function AutoEvents:tryOpenRaidChest()
	local raidChest = Utils.getRemote("RaidChest")
	if not self.config.AUTO_RAID_CHEST or not raidChest then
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
	self.orch:equipStoneFor("Raid")
	task.wait(0.25)
	pcall(function()
		raidChest:FireServer("Open")
	end)
	self:setStatus("เปิดกล่อง Raid Chest อัตโนมัติ (Lucky Stone) ✓")
	return true
end

function AutoEvents:stepLoop()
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
			self.orch:stopTrainingSafely()
			self.orch:equipStoneFor("Raid")
			local raidConfig = Utils.getShared("RaidConfig")
			local raidId = (raidConfig and raidConfig.PlanetId) or "Raid"
			local curPid = self.orch:getCurrentPlanetId()
			local shipTravel = Utils.getRemote("ShipTravel")

			if curPid ~= raidId and shipTravel then
				if curPid and curPid ~= raidId then
					self.raidReturnPlanet = curPid
				end
				if (os.clock() - self.lastTravelAt) >= 4.0 then
					self.lastTravelAt = os.clock()
					self:setStatus("กำลังวาร์ปไป Raid Boss (Rogue World)...")
					pcall(function()
						shipTravel:InvokeServer(raidId)
					end)
					task.wait(1.0)
					return
				end
			end

			local hitPos, isDrone = self:findRaidTarget()
			if hitPos then
				self.combat:fireCombatSuite(raidId, hitPos, true)
				local rs = self.orch:getRaidState()
				local phase = rs and tostring(rs:GetAttribute("PhaseId") or "Active") or "Active"
				if isDrone then
					self:setStatus("⚔️ Raid: ยิง Shield Drone (" .. phase .. ")!")
				else
					self:setStatus("⚔️ Raid Boss: กำลังโจมตี (" .. phase .. ")")
				end
			else
				self:setStatus("⚔️ Raid: รอเป้าหมายโหลด...")
			end
			task.wait(0.18)
			return
		end
	else
		if self.orch.activeOwner == "Raid" then
			self.orch:release("Raid")
			local shipTravel = Utils.getRemote("ShipTravel")
			if self.raidReturnPlanet and shipTravel then
				local retId = self.raidReturnPlanet
				self.raidReturnPlanet = nil
				pcall(function()
					shipTravel:InvokeServer(retId)
				end)
			end
		end
	end

	-- 2. Priority 80: Active Snow Blast (:15, 2m) — Fast Easy Planets #1..#10 + M1 ONLY (30 Snowflakes flat per planet!)
	if self.config.AUTO_CANDY and self.orch:isCandyActive() then
		if self.orch:claim("CandyCrash", self.orch.PRIORITY.CANDY) then
			if not self.candyReturnPlanet then
				self.candyReturnPlanet = self.orch:getCurrentPlanetId()
				self.combat.ringCursor = 1
				self.combat.easyRingCursor = 1
			end
			self.orch:stopTrainingSafely()
			self.orch:equipStoneFor("Combat")
			if self.config.SNOW_FAST_MODE ~= false then
				self.combat:runFastEasyRingTick("❄️ Snow Blast")
				self:setStatus(self.combat.statusText)
				task.wait(0.08)
			else
				self.combat:runStepDownRingTick("❄️ Snow Blast", false)
				self:setStatus(self.combat.statusText)
				task.wait(0.16)
			end
			return
		end
	else
		if self.orch.activeOwner == "CandyCrash" then
			self.orch:release("CandyCrash")
			local shipTravel = Utils.getRemote("ShipTravel")
			if self.candyReturnPlanet and shipTravel then
				local retId = self.candyReturnPlanet
				self.candyReturnPlanet = nil
				pcall(function()
					shipTravel:InvokeServer(retId)
				end)
			end
		end
	end

	local rOn, rSec = self.orch:getRaidCountdown()
	local cOn, cSec = self.orch:getCandyCountdown()
	self:setStatus(string.format(
		"รออีเวนต์ · Raid %s · Snow Blast %s",
		rOn and "NOW" or Utils.fmtTime(rSec),
		cOn and "NOW" or Utils.fmtTime(cSec)
	))
	task.wait(0.6)
end

function AutoEvents:setEnabled(nextState)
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

function AutoEvents:isEnabled()
	return self.config.AUTO_RAID or self.config.AUTO_CANDY
end

function AutoEvents:mountTab(page, palette, onStateChanged)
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
		Text = "Raid (:00): --:-- · Snow Blast (:15): --:--",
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

	local snowFastBtn = make("TextButton", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 28),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, snowFastBtn)

	make("TextLabel", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 38),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "Snow Blast (:15) แจก 30 Snowflakes คงที่ต่อดาว! โหมดไวจะวนดาวง่าย #1→#10 และกด M1 ล้วน (ไม่รออนิเมชันสกิล)",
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
	table.insert(self.connections, snowFastBtn.Activated:Connect(function()
		self.config.SNOW_FAST_MODE = not (self.config.SNOW_FAST_MODE ~= false)
		onStateChanged()
	end))

	return function()
		local rOn, rSec = self.orch:getRaidCountdown()
		local cOn, cSec = self.orch:getCandyCountdown()
		clockLbl.Text = string.format(
			"Raid (:00): %s · Snow Blast (:15): %s",
			rOn and ("ACTIVE " .. Utils.fmtTime(rSec)) or Utils.fmtTime(rSec),
			cOn and ("ACTIVE " .. Utils.fmtTime(cSec)) or Utils.fmtTime(cSec)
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

		candyBtn.BackgroundColor3 = self.config.AUTO_CANDY and palette.On or palette.Off
		candyBtn.Text = self.config.AUTO_CANDY and "● Auto Snow Blast (:15): เปิดใช้งาน" or "○ Auto Snow Blast (:15): ปิดอยู่"

		chestBtn.BackgroundColor3 = self.config.AUTO_RAID_CHEST and palette.AccentDim or palette.BtnAlt
		chestBtn.Text = self.config.AUTO_RAID_CHEST and "เปิด Raid Chest อัตโนมัติ (+Lucky Stone): เปิด" or "เปิด Raid Chest อัตโนมัติ: ปิด"

		local fastOn = (self.config.SNOW_FAST_MODE ~= false)
		snowFastBtn.BackgroundColor3 = fastOn and palette.AccentDim or palette.BtnAlt
		snowFastBtn.Text = fastOn and "❄️ โหมดไว (ดาวง่าย #1-10 · M1 ล้วนไม่ใช้สกิล): เปิด" or "❄️ โหมดเดิม (ลูปถอย 2 ขั้น + ใช้สกิล)"
	end
end

function AutoEvents:start()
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
				warn("[AutoEvents] " .. tostring(err))
				task.wait(1)
			end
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
