--[[
	AutoEvents Module v5.2 — Auto Infinite Solo + Raid (:00) + Snow Blast (:15) Fast Easy Ring
	- Auto Infinite Solo (Priority 110): Creates/launches solo Infinite runs via InfiniteAction("Start"/"Go"),
	  listens to InfiniteFx for exact Pulse & Gas warnings, flies safely outside Pulse (3.2x radius) and
	  repositions onto the safest Gas-free side of the planet while keeping full DPS active!
	- Auto Raid (Priority 100): Travels to Raid planet, hovers at Shield Drones (>= 3 hits),
	  attacks boss with full skill suite, equips Lucky ("Echo") stone before opening RaidChest, returns after!
	- Auto Snow Blast (Priority 80): Fast easy planets #1..#10 + M1 ONLY (30 Snowflakes flat per planet!).
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoEvents = {}
AutoEvents.__index = AutoEvents

local DEFAULT_CONFIG = {
	AUTO_RAID = false,
	AUTO_RAID_CHEST = true,
	AUTO_CANDY = false,
	SNOW_FAST_MODE = true, -- Snow Blast: easy planets #1..#10 + M1 ONLY (no slow skills!)
	AUTO_TREE = false,     -- Christmas Tree Event (:22 / :52, 5m) -> up to +1,000 Snowflakes!
	AUTO_INFINITE = false,
	AUTO_INFINITE_REQUEUE = true,
	AUTO_INFINITE_DODGE = true,
}

-- 26 evenly spread unit directions on the sphere for deterministic Gas cone avoidance
local SPHERE_DIRS = {}
do
	for ix = -1, 1 do
		for iy = -1, 1 do
			for iz = -1, 1 do
				if ix ~= 0 or iy ~= 0 or iz ~= 0 then
					table.insert(SPHERE_DIRS, Vector3.new(ix, iy, iz).Unit)
				end
			end
		end
	end
end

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
		lastInfStartAt = 0,
		lastInfGoAt = 0,
		infFirstStartPending = false,
		infPulse = nil,
		infGas = nil,
		infFxConn = nil,
		infHazardLabel = "SAFE",
		infLastTotalRerolls = 0,
		infStatusText = "ปิดอยู่",
		treeLights = {},
		treeFxConn = nil,
		lastTreeJoinAt = 0,
		lastTreeHitAt = 0,
		lastTreeTakeAt = 0,
		treeStatusText = "ปิดอยู่",
		raidReturnPlanet = nil,
		candyReturnPlanet = nil,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoEvents)
end

function AutoEvents:ensureInfiniteFxListener()
	if self.infFxConn then
		return
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local fx = remotes and remotes:FindFirstChild("InfiniteFx")
	if not fx or not fx:IsA("RemoteEvent") then
		return
	end
	self.infFxConn = fx.OnClientEvent:Connect(function(evName, payload)
		if type(evName) ~= "string" or type(payload) ~= "table" then
			return
		end
		local slot = tonumber(payload.Slot)
		if not slot then
			return
		end
		if evName == "End" then
			if self.infPulse and self.infPulse.slot == slot then
				self.infPulse = nil
			end
			if self.infGas and self.infGas.slot == slot then
				self.infGas = nil
			end
		elseif evName == "Wave" then
			if self.infPulse and self.infPulse.slot == slot and self.infPulse.planetId ~= payload.PlanetId then
				self.infPulse = nil
			end
			if self.infGas and self.infGas.slot == slot and self.infGas.planetId ~= payload.PlanetId then
				self.infGas = nil
			end
		elseif evName == "Pulse" then
			if type(payload.At) == "number" then
				self.infPulse = {
					slot = slot,
					planetId = payload.PlanetId,
					at = payload.At,
				}
			end
		elseif evName == "Gas" then
			if type(payload.At) == "number" and type(payload.Dirs) == "table" then
				local unitDirs = {}
				for _, d in ipairs(payload.Dirs) do
					if typeof(d) == "Vector3" and d.Magnitude > 0.001 then
						table.insert(unitDirs, d.Unit)
					end
				end
				if #unitDirs > 0 then
					self.infGas = {
						slot = slot,
						planetId = payload.PlanetId,
						at = payload.At,
						dirs = unitDirs,
					}
				end
			end
		elseif evName == "Drop" then
			local amt = tonumber(payload.Amount) or 0
			if amt > 0 then
				self.infLastTotalRerolls = self.infLastTotalRerolls + amt
			end
		end
	end)
end

function AutoEvents:isInfiniteUnlocked()
	local ic = Utils.getShared("InfiniteConfig")
	if ic and type(ic.Unlocked) == "function" then
		local ok, res = pcall(ic.Unlocked, LocalPlayer)
		if ok then
			return res == true
		end
	end
	local ob = LocalPlayer:GetAttribute("Obliterated_Sun")
	return (type(ob) == "number" and ob >= 1) or (ob == true)
end

function AutoEvents:getInfiniteRunState()
	local slot = tonumber(LocalPlayer:GetAttribute("InfiniteSlot"))
	if not slot then
		return nil, nil, nil, 0, "Wave", nil
	end
	local folder = ReplicatedStorage:FindFirstChild("InfiniteState")
	local stateObj = folder and folder:FindFirstChild(tostring(slot))
	if not stateObj then
		return slot, nil, nil, 0, "Wave", nil
	end
	local stateName = tostring(stateObj:GetAttribute("State") or "")
	local waveNum = tonumber(stateObj:GetAttribute("Wave")) or 1
	local waveKind = tostring(stateObj:GetAttribute("Kind") or "Wave")
	local planetId = stateObj:GetAttribute("PlanetId")
	if type(planetId) ~= "string" or planetId == "" then
		planetId = nil
	end
	return slot, stateObj, stateName, waveNum, waveKind, planetId
end

function AutoEvents:computeSafeInfiniteDir(currentDir, gasDirs)
	local bestDir = currentDir
	local bestMaxDot = math.huge
	local bestAlign = -1

	local function evalCandidate(cand)
		local maxDot = -1
		for _, g in ipairs(gasDirs) do
			local d = cand:Dot(g)
			if d > maxDot then
				maxDot = d
			end
		end
		local align = cand:Dot(currentDir)
		-- Minimize maxDot against ALL gas cones; break near-ties toward currentDir so camera stays steady
		if maxDot < (bestMaxDot - 0.04) or (math.abs(maxDot - bestMaxDot) <= 0.04 and align > bestAlign) then
			bestMaxDot = maxDot
			bestAlign = align
			bestDir = cand
		end
	end

	evalCandidate(currentDir)
	for _, cand in ipairs(SPHERE_DIRS) do
		evalCandidate(cand)
	end
	if #gasDirs > 0 then
		evalCandidate(-gasDirs[1])
	end

	-- InfiniteConfig.Gas.Angle = 0.42 rad (~24°). cos(0.62) ~= 0.81 gives a comfortable ~11° safety buffer outside every cone.
	local allBlocked = (bestMaxDot > math.cos(0.62))
	return bestDir, allBlocked
end

function AutoEvents:fireInfiniteAction(verb)
	local infAction = Utils.getRemote("InfiniteAction")
	if infAction then
		pcall(function()
			infAction:FireServer(verb)
		end)
		return true
	end
	return false
end

function AutoEvents:resolveInfinitePlanet(planetId)
	local planets = workspace:FindFirstChild("Planets")
	local pObj = planets and planetId and planets:FindFirstChild(planetId) or nil
	if pObj then
		local center = pObj:GetAttribute("Center")
		local radius = pObj:GetAttribute("RadiusStuds")
		if typeof(center) == "Vector3" and type(radius) == "number" then
			return pObj, center, radius
		end
	end
	local pc = Utils.getShared("PlanetConfig")
	if pc and type(pc.ById) == "table" and planetId and pc.ById[planetId] then
		local def = pc.ById[planetId]
		if typeof(def.Position) == "Vector3" then
			local r = 120
			if type(pc.RadiusStuds) == "function" then
				local okR, valR = pcall(pc.RadiusStuds, def)
				if okR and type(valR) == "number" then
					r = valR
				end
			elseif type(def.Radius) == "number" then
				r = def.Radius
			end
			return pObj, def.Position, r
		end
	end
	return pObj, nil, nil
end

function AutoEvents:stepInfiniteSolo()
	self:ensureInfiniteFxListener()

	if not self:isInfiniteUnlocked() then
		self.infStatusText = "ยังไม่ปลดล็อก (ต้องทำลายดาว Sun ก่อน)"
		self:setStatus("♾️ Infinite: " .. self.infStatusText)
		self.orch:release("Infinite")
		task.wait(0.8)
		return
	end

	if not self.orch:claim("Infinite", self.orch.PRIORITY.INFINITE) then
		return
	end

	self.orch:stopTrainingSafely()
	self.orch:equipStoneFor("Combat")

	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local slot, stateObj, stateName, waveNum, waveKind, planetId = self:getInfiniteRunState()

	-- Case 1: Not inside any active run -> Start a solo run if pending or Auto-Requeue is ON
	if not slot or not stateObj or stateName == "Ended" then
		self.infHazardLabel = "IDLE"
		self.infPulse = nil
		self.infGas = nil
		if self.infFirstStartPending or self.config.AUTO_INFINITE_REQUEUE then
			if (now - self.lastInfStartAt) >= 3.5 then
				self.lastInfStartAt = now
				self.infFirstStartPending = false
				self.infLastTotalRerolls = 0
				self:fireInfiniteAction("Start")
				self.infStatusText = "กำลังสร้างห้อง Solo Infinite..."
				self:setStatus("♾️ " .. self.infStatusText)
			else
				local waitLeft = math.max(0, 3.5 - (now - self.lastInfStartAt))
				self.infStatusText = string.format("รอเริ่มรอบใหม่ใน %.1fs...", waitLeft)
				self:setStatus("♾️ " .. self.infStatusText)
			end
		else
			self.infStatusText = "จบรอบแล้ว (ปิดลงซ้ำอัตโนมัติ)"
			self:setStatus("♾️ " .. self.infStatusText)
		end
		task.wait(0.35)
		return
	end

	-- Case 2: Lobby phase -> Immediately launch with "Go" when hosting private lobby
	if stateName == "Lobby" then
		self.infHazardLabel = "LOBBY"
		local isHost = (stateObj:GetAttribute("Host") == LocalPlayer.UserId)
		local isPrivate = (stateObj:GetAttribute("Private") == true)
		local endsAt = tonumber(stateObj:GetAttribute("LobbyEnds")) or serverNow
		local rem = math.max(0, math.ceil(endsAt - serverNow))
		if isHost and isPrivate and (now - self.lastInfGoAt) >= 1.2 then
			self.lastInfGoAt = now
			self:fireInfiniteAction("Go")
			self.infStatusText = "กำลังกด Go เริ่ม Solo..."
		else
			self.infStatusText = string.format("อยู่ใน Lobby (เริ่มใน %ds)", rem)
		end
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.35)
		return
	end

	-- Case 3: Intermission / Spawning
	if stateName == "Spawning" or stateName == "Cleared" then
		self.infHazardLabel = "WAIT"
		if stateName == "Cleared" then
			self.infPulse = nil
			self.infGas = nil
			self.infStatusText = string.format("ผ่าน Wave %d! รอเวฟถัดไป...", waveNum)
		else
			self.infStatusText = string.format("Wave %d (%s) กำลังเกิด...", waveNum, waveKind)
		end
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.20)
		return
	end

	-- Case 4: Fighting!
	local waitUntil = tonumber(LocalPlayer:GetAttribute("InfiniteWaitUntil"))
	if waitUntil and waitUntil > serverNow then
		self.infHazardLabel = "RESPAWN"
		self.infStatusText = string.format("Wave %d · รอเกิดใหม่ (%ds)", waveNum, math.ceil(waitUntil - serverNow))
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.25)
		return
	end

	if not planetId then
		self.infStatusText = string.format("Wave %d · รอข้อมูลดาว...", waveNum)
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.20)
		return
	end

	local planetObj, center, radius = self:resolveInfinitePlanet(planetId)
	if not center or not radius then
		self.infStatusText = string.format("Wave %d · รอโหลด %s...", waveNum, planetId)
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.20)
		return
	end

	local _, _, hrp = Utils.getCharParts()
	local curDir = Vector3.new(0, 0.35, 1).Unit
	if hrp then
		local delta = hrp.Position - center
		if delta.Magnitude > 1 then
			curDir = delta.Unit
		end
	end

	local dodgeOn = (self.config.AUTO_INFINITE_DODGE ~= false)
	local ic = Utils.getShared("InfiniteConfig")
	local pulseThrow = (ic and ic.Pulse and ic.Pulse.Reach and (ic.Pulse.Reach + 0.55)) or 3.15
	local gasLinger = (ic and ic.Gas and ic.Gas.Linger) or 3.0
	local gasSafeMult = (ic and ic.Gas and ic.Gas.Reach and (ic.Gas.Reach + 0.35)) or 2.25

	local gasActive = false
	if dodgeOn and self.infGas and self.infGas.slot == slot then
		if self.infGas.planetId == nil or self.infGas.planetId == planetId then
			if serverNow >= (self.infGas.at - 1.45) and serverNow <= (self.infGas.at + gasLinger + 0.35) then
				gasActive = true
			elseif serverNow > (self.infGas.at + gasLinger + 0.35) then
				self.infGas = nil
			end
		end
	end

	local pulseActive = false
	if dodgeOn and self.infPulse and self.infPulse.slot == slot then
		if self.infPulse.planetId == nil or self.infPulse.planetId == planetId then
			if serverNow >= (self.infPulse.at - 1.35) and serverNow <= (self.infPulse.at + 0.40) then
				pulseActive = true
			elseif serverNow > (self.infPulse.at + 0.40) then
				self.infPulse = nil
			end
		end
	end

	local safeDir = curDir
	local allGasBlocked = false
	if gasActive and self.infGas and self.infGas.dirs then
		safeDir, allGasBlocked = self:computeSafeInfiniteDir(curDir, self.infGas.dirs)
	end

	local hpPct = nil
	if planetObj then
		local hp = tonumber(planetObj:GetAttribute("Health"))
		local hpMax = tonumber(planetObj:GetAttribute("HealthMax"))
		if hp and hpMax and hpMax > 0 then
			hpPct = math.clamp((hp / hpMax) * 100, 0, 100)
		end
	end
	local hpTxt = hpPct and string.format("HP %.0f%%", hpPct) or "กำลังตี"

	if pulseActive then
		self.infHazardLabel = "PULSE DODGE"
		local escapePos = center + safeDir * (radius * pulseThrow)
		Utils.hoverAtTarget(escapePos, center)
		self.infStatusText = string.format("W%d (%s) · %s · 🛡️ หลบ Pulse!", waveNum, waveKind, hpTxt)
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.10)
		return
	end

	if gasActive and allGasBlocked then
		self.infHazardLabel = "GAS OUT"
		local escapePos = center + safeDir * (radius * gasSafeMult)
		Utils.hoverAtTarget(escapePos, center)
		self.infStatusText = string.format("W%d (%s) · %s · 🛡️ หนีนอก Gas!", waveNum, waveKind, hpTxt)
		self:setStatus("♾️ " .. self.infStatusText)
		task.wait(0.10)
		return
	end

	local worthArtillery = (waveKind == "Boss" or waveKind == "Mini") and (hpPct == nil or hpPct > 45)
	local hitPos = self.combat:raycastPlanetRock(center, radius, false, safeDir)
	self.combat:positionAtRock(center, radius, hitPos, safeDir)
	self.combat:fireCombatSuite(planetId, hitPos, worthArtillery, false)

	if gasActive then
		self.infHazardLabel = "GAS DODGE"
		self.infStatusText = string.format("W%d (%s) · %s · 🛡️ หลบกรวย Gas", waveNum, waveKind, hpTxt)
	else
		self.infHazardLabel = "SAFE"
		self.infStatusText = string.format("W%d (%s) · %s", waveNum, waveKind, hpTxt)
	end
	self:setStatus("♾️ " .. self.infStatusText)
	task.wait(0.14)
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

function AutoEvents:ensureTreeFxListener()
	if self.treeFxConn then
		return
	end
	local treeFolder = ReplicatedStorage:FindFirstChild("TreeTest")
	local fx = treeFolder and treeFolder:FindFirstChild("Fx")
	if not fx or not fx:IsA("RemoteEvent") then
		return
	end
	self.treeFxConn = fx.OnClientEvent:Connect(function(evName, payload)
		if evName == "Lights" and type(payload) == "table" then
			if payload.Clear then
				table.clear(self.treeLights)
			end
			if type(payload.Remove) == "table" then
				for _, rid in ipairs(payload.Remove) do
					self.treeLights[rid] = nil
				end
			end
			if type(payload.Add) == "table" then
				for _, item in ipairs(payload.Add) do
					if type(item) == "table" and item.Id ~= nil and typeof(item.At) == "Vector3" then
						self.treeLights[item.Id] = {
							Id = item.Id,
							At = item.At,
							Gold = (item.Gold == true),
							Asked = 0,
						}
					end
				end
			end
		elseif evName == "End" then
			table.clear(self.treeLights)
		end
	end)
end

function AutoEvents:stepTreeEvent()
	self:ensureTreeFxListener()
	local treeFolder = ReplicatedStorage:FindFirstChild("TreeTest")
	local st = treeFolder and treeFolder:FindFirstChild("State")
	local action = treeFolder and treeFolder:FindFirstChild("Action")
	if not st or not action or not action:IsA("RemoteEvent") then
		return false
	end

	local phase = st:GetAttribute("Phase")
	local inTree = (LocalPlayer:GetAttribute("TreeIn") == true)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()

	-- Join the event automatically once it opens (wait for TrainingBar to clear, matching TreePopClient!)
	if not inTree then
		if (now - self.lastTreeJoinAt) >= 2.0 then
			self.lastTreeJoinAt = now
			if LocalPlayer:GetAttribute("TrainingBar") ~= nil then
				self.orch:stopTrainingSafely()
				local wStart = os.clock()
				while LocalPlayer:GetAttribute("TrainingBar") ~= nil and (os.clock() - wStart) < 1.5 do
					task.wait(0.05)
				end
			end
			pcall(function()
				action:FireServer("Join")
			end)
			self.treeStatusText = "กำลังวาร์ปเข้า Tree Event..."
			self:setStatus("🎄 " .. self.treeStatusText)
		end
		task.wait(0.35)
		return true
	end

	if phase ~= "Play" then
		self.treeStatusText = "อยู่ในสนาม · รอเริ่ม (" .. tostring(phase or "Intro") .. ")..."
		self:setStatus("🎄 " .. self.treeStatusText)
		task.wait(0.25)
		return true
	end

	local okCfg, tc = pcall(function()
		local mod = treeFolder:FindFirstChild("TreeConfig")
		return mod and require(mod) or nil
	end)
	if not okCfg then
		tc = nil
	end
	local center = (tc and typeof(tc.Center) == "Vector3") and tc.Center or Vector3.new(0, 400, 200000)
	local treeHeight = (tc and tc.Tree and tc.Tree.Height) or 1200
	local treeRadius = (tc and tc.Tree and tc.Tree.Radius) or 380
	local tiers = (tc and tc.Tree and tc.Tree.Tiers) or 5
	local takeRadius = (tc and tc.Light and tc.Light.Radius) or 46

	local tier = tonumber(st:GetAttribute("Tier")) or 1
	local hung = tonumber(st:GetAttribute("Hung")) or 0
	local need = tonumber(st:GetAttribute("Need")) or 14
	local carry = tonumber(LocalPlayer:GetAttribute("TreeCarry")) or 0

	-- 1. If Krampus is active & hittable -> prioritize knocking him off!
	local krRaw = st:GetAttribute("Krampus")
	local krData = nil
	if type(krRaw) == "string" and krRaw ~= "" then
		local okJ, dec = pcall(function()
			return HttpService:JSONDecode(krRaw)
		end)
		if okJ and type(dec) == "table" then
			krData = dec
		end
	elseif type(krRaw) == "table" then
		krData = krRaw
	end

	if krData and krData.Kind and krData.Kind ~= "Top" and krData.Kind ~= "Fall" and krData.Kind ~= "Stun" and krData.Kind ~= "Blast" and krData.Kind ~= "Leave" then
		local krPos = nil
		if tc and type(tc.KrampusAt) == "function" then
			local okP, p = pcall(tc.KrampusAt, krData, serverNow)
			if okP and typeof(p) == "Vector3" then
				krPos = p
			end
		elseif typeof(krData.From) == "Vector3" then
			krPos = krData.From
		elseif type(krData.From) == "table" then
			krPos = Vector3.new(krData.From[1] or 0, krData.From[2] or 0, krData.From[3] or 0)
		end
		if krPos then
			local outVec = Vector3.new(krPos.X - center.X, 0, krPos.Z - center.Z)
			local outDir = (outVec.Magnitude > 1) and outVec.Unit or Vector3.new(0, 0, 1)
			Utils.hoverAtTarget(krPos + outDir * 68, krPos)
			if (now - self.lastTreeHitAt) >= 0.38 then
				self.lastTreeHitAt = now
				pcall(function()
					action:FireServer("Hit")
				end)
			end
			local hits = tonumber(st:GetAttribute("Hits")) or 0
			local hitsNeed = tonumber(st:GetAttribute("HitsNeed")) or 12
			self.treeStatusText = string.format("T%d/%d · ตี Krampus (%d/%d)", tier, tiers, hits, hitsNeed)
			self:setStatus("🎄 " .. self.treeStatusText)
			task.wait(0.10)
			return true
		end
	end

	-- 2. If carrying lights (or >= 3 lights) -> fly straight to current Tier surface so server auto-hangs them!
	if carry > 0 then
		local tierH = treeHeight / tiers
		local midY = (tier - 0.5) * tierH
		local rAt = treeRadius * math.clamp(1 - midY / treeHeight, 0, 1)
		local _, _, hrp = Utils.getCharParts()
		local angle = 0
		if hrp then
			angle = math.atan2(hrp.Position.Z - center.Z, hrp.Position.X - center.X)
		end
		local hangPos = center + Vector3.new(math.cos(angle) * (rAt + 42), midY, math.sin(angle) * (rAt + 42))
		local lookPos = center + Vector3.new(0, midY, 0)
		Utils.hoverAtTarget(hangPos, lookPos)
		self.treeStatusText = string.format("T%d/%d (%d/%d) · แขวนไฟ (%d)", tier, tiers, hung, need, carry)
		self:setStatus("🎄 " .. self.treeStatusText)
		task.wait(0.12)
		return true
	end

	-- 3. Collect nearest loose light (Gold light prioritized!)
	local _, _, hrp = Utils.getCharParts()
	local myPos = hrp and hrp.Position or center
	local bestLight = nil
	local bestScore = math.huge
	local takeIds = {}

	for id, light in pairs(self.treeLights) do
		if (now - (light.Asked or 0)) > 1.2 then
			local d = (light.At - myPos).Magnitude
			local score = light.Gold and (d * 0.45) or d
			if score < bestScore then
				bestScore = score
				bestLight = light
			end
			if d <= (takeRadius + 16) and #takeIds < 12 then
				light.Asked = now
				table.insert(takeIds, id)
			end
		end
	end

	if #takeIds > 0 and (now - self.lastTreeTakeAt) >= 0.25 then
		self.lastTreeTakeAt = now
		pcall(function()
			action:FireServer("Take", takeIds)
		end)
	end

	if bestLight then
		Utils.hoverAtTarget(bestLight.At, bestLight.At + Vector3.new(0, 0, 1))
		local d = (bestLight.At - myPos).Magnitude
		if d <= (takeRadius + 16) and #takeIds == 0 then
			bestLight.Asked = now
			pcall(function()
				action:FireServer("Take", { bestLight.Id })
			end)
		end
		self.treeStatusText = string.format("T%d/%d (%d/%d) · เก็บไฟ%s", tier, tiers, hung, need, bestLight.Gold and " ★ทอง" or "")
		self:setStatus("🎄 " .. self.treeStatusText)
		task.wait(0.12)
		return true
	end

	self.treeStatusText = string.format("T%d/%d (%d/%d) · รอไฟตก...", tier, tiers, hung, need)
	self:setStatus("🎄 " .. self.treeStatusText)
	task.wait(0.20)
	return true
end

function AutoEvents:stepLoop()
	self:tryOpenRaidChest()
	self:ensureTreeFxListener()
	self:ensureInfiniteFxListener()

	if not self.config.AUTO_RAID and not self.config.AUTO_CANDY and not self.config.AUTO_TREE and not self.config.AUTO_INFINITE then
		self.orch:release("Infinite")
		self.orch:release("TreeEvent")
		self.orch:release("Raid")
		self.orch:release("CandyCrash")
		task.wait(0.5)
		return
	end

	-- 0. Priority 110: Auto Infinite (Solo) — owns full focus until turned OFF
	if self.config.AUTO_INFINITE then
		self:stepInfiniteSolo()
		return
	elseif self.orch.activeOwner == "Infinite" then
		self.orch:release("Infinite")
		self.infHazardLabel = "IDLE"
	end

	-- 0.5. Priority 95: Active Christmas Tree Event (:22 / :52, 5m) -> up to +1,000 Snowflakes!
	if self.config.AUTO_TREE and self.orch:isTreeActive() then
		if self.orch:claim("TreeEvent", self.orch.PRIORITY.TREE) then
			self:stepTreeEvent()
			return
		end
	elseif self.orch.activeOwner == "TreeEvent" then
		if LocalPlayer:GetAttribute("TreeIn") == true then
			local tf = ReplicatedStorage:FindFirstChild("TreeTest")
			local act = tf and tf:FindFirstChild("Action")
			if act then
				pcall(function()
					act:FireServer("Toggle")
				end)
			end
			local waitStart = os.clock()
			while LocalPlayer:GetAttribute("TreeIn") == true and (os.clock() - waitStart) < 1.5 do
				task.wait(0.1)
			end
		end
		table.clear(self.treeLights)
		self.orch:release("TreeEvent")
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
				self.combat:fireCombatSuite(raidId, hitPos, not isDrone)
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
	local tOn, tSec = self.orch:getTreeCountdown()
	self:setStatus(string.format(
		"รออีเวนต์ · Raid %s · Snow %s · Tree %s",
		rOn and "NOW" or Utils.fmtTime(rSec),
		cOn and "NOW" or Utils.fmtTime(cSec),
		tOn and "NOW" or Utils.fmtTime(tSec)
	))
	task.wait(0.6)
end

function AutoEvents:setEnabled(nextState)
	self.config.AUTO_RAID = nextState
	self.config.AUTO_CANDY = nextState
	self.config.AUTO_TREE = nextState
	if not nextState then
		self.config.AUTO_INFINITE = false
		self.infFirstStartPending = false
		self.orch:release("Infinite")
		self.orch:release("TreeEvent")
		self.orch:release("Raid")
		self.orch:release("CandyCrash")
		self.infStatusText = "ปิดอยู่"
		self.treeStatusText = "ปิดอยู่"
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoEvents:isEnabled()
	return self.config.AUTO_RAID or self.config.AUTO_CANDY or self.config.AUTO_TREE or self.config.AUTO_INFINITE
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
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "Snow Blast (:15) แจก 30 Snowflakes คงที่ต่อดาว! โหมดไวจะวนดาวง่าย #1→#10 และกด M1 ล้วน (ไม่รออนิเมชันสกิล)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	local infCard = make("Frame", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 50),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, infCard)
	make("UIStroke", { Color = palette.Purple, Thickness = 1.2 }, infCard)

	local infTopLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "♾️ Infinite Solo · Best: 0 · Hazard: IDLE",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, infCard)

	local infStatusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 18),
		Font = Enum.Font.GothamBold,
		Text = self.infStatusText,
		TextSize = 11,
		TextColor3 = palette.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, infCard)

	local infBtn = make("TextButton", {
		LayoutOrder = 8,
		Size = UDim2.new(1, 0, 0, 36),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, infBtn)
	local infStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.2 }, infBtn)

	local infSubRow = make("Frame", {
		LayoutOrder = 9,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, infSubRow)

	local infRequeueBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.42, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = palette.TextMain,
	}, infSubRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, infRequeueBtn)

	local infDodgeBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.38, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = palette.TextMain,
	}, infSubRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, infDodgeBtn)

	local infLeaveBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.20, -4, 1, 0),
		BackgroundColor3 = palette.Off,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "Leave",
		TextSize = 10,
		TextColor3 = palette.TextMain,
	}, infSubRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, infLeaveBtn)

	local treeBtn = make("TextButton", {
		LayoutOrder = 10,
		Size = UDim2.new(1, 0, 0, 34),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, treeBtn)
	local treeStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.2 }, treeBtn)

	table.insert(self.connections, treeBtn.Activated:Connect(function()
		self.config.AUTO_TREE = not self.config.AUTO_TREE
		if not self.config.AUTO_TREE then
			self.orch:release("TreeEvent")
			self.treeStatusText = "ปิดอยู่"
		else
			self:ensureTreeFxListener()
		end
		onStateChanged()
	end))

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
	table.insert(self.connections, infBtn.Activated:Connect(function()
		self.config.AUTO_INFINITE = not self.config.AUTO_INFINITE
		if self.config.AUTO_INFINITE then
			self.infFirstStartPending = true
			self.lastInfStartAt = 0
			self:ensureInfiniteFxListener()
		else
			self.infFirstStartPending = false
			self.orch:release("Infinite")
			self.infHazardLabel = "IDLE"
			self.infStatusText = "ปิดอยู่"
		end
		onStateChanged()
	end))
	table.insert(self.connections, infRequeueBtn.Activated:Connect(function()
		self.config.AUTO_INFINITE_REQUEUE = not self.config.AUTO_INFINITE_REQUEUE
		onStateChanged()
	end))
	table.insert(self.connections, infDodgeBtn.Activated:Connect(function()
		self.config.AUTO_INFINITE_DODGE = not (self.config.AUTO_INFINITE_DODGE ~= false)
		onStateChanged()
	end))
	table.insert(self.connections, infLeaveBtn.Activated:Connect(function()
		self.config.AUTO_INFINITE = false
		self.infFirstStartPending = false
		self:fireInfiniteAction("Leave")
		self.orch:release("Infinite")
		self.infHazardLabel = "IDLE"
		self.infStatusText = "ออกจากห้อง Infinite แล้ว"
		onStateChanged()
	end))

	return function()
		local rOn, rSec = self.orch:getRaidCountdown()
		local cOn, cSec = self.orch:getCandyCountdown()
		local tOn, tSec = self.orch:getTreeCountdown()
		clockLbl.Text = string.format(
			"Raid %s · Snow %s · Tree %s",
			rOn and ("NOW " .. Utils.fmtTime(rSec)) or Utils.fmtTime(rSec),
			cOn and ("NOW " .. Utils.fmtTime(cSec)) or Utils.fmtTime(cSec),
			tOn and ("NOW " .. Utils.fmtTime(tSec)) or Utils.fmtTime(tSec)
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

		local bestWave = tonumber(LocalPlayer:GetAttribute("InfiniteBest")) or 0
		infTopLbl.Text = string.format(
			"♾️ Infinite Solo · Best: W%d · Reroll รอบนี้: +%d · %s",
			bestWave,
			self.infLastTotalRerolls,
			self.infHazardLabel
		)
		infStatusLbl.Text = self.infStatusText

		if self.config.AUTO_INFINITE then
			infBtn.BackgroundColor3 = palette.On
			infStroke.Color = palette.OnBright
			infBtn.Text = "● ♾️ Auto Infinite (Solo): เปิดใช้งาน"
		else
			infBtn.BackgroundColor3 = palette.Off
			infStroke.Color = palette.OffBright
			infBtn.Text = "○ ♾️ Auto Infinite (Solo): ปิดอยู่"
		end

		infRequeueBtn.BackgroundColor3 = self.config.AUTO_INFINITE_REQUEUE and palette.AccentDim or palette.BtnAlt
		infRequeueBtn.Text = self.config.AUTO_INFINITE_REQUEUE and "ลงซ้ำ: เปิด" or "ลงซ้ำ: ปิด"

		local dodgeOn = (self.config.AUTO_INFINITE_DODGE ~= false)
		infDodgeBtn.BackgroundColor3 = dodgeOn and palette.AccentDim or palette.BtnAlt
		infDodgeBtn.Text = dodgeOn and "🛡️ หลบ Gas/Pulse: เปิด" or "หลบ Gas/Pulse: ปิด"

		if self.config.AUTO_TREE then
			treeBtn.BackgroundColor3 = palette.On
			treeStroke.Color = palette.OnBright
			treeBtn.Text = string.format("● 🎄 Auto Tree (:22 · +1K Snow): เปิด (%s)", self.treeStatusText)
		else
			treeBtn.BackgroundColor3 = palette.Off
			treeStroke.Color = palette.OffBright
			treeBtn.Text = "○ 🎄 Auto Tree (:22 · 5m · +1K Snow): ปิดอยู่"
		end
	end
end

function AutoEvents:start()
	if self.running then
		return
	end
	self.running = true
	self:ensureTreeFxListener()
	self:ensureInfiniteFxListener()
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
	self.orch:release("Infinite")
	self.orch:release("TreeEvent")
	self.orch:release("Raid")
	self.orch:release("CandyCrash")
	if self.infFxConn then
		self.infFxConn:Disconnect()
		self.infFxConn = nil
	end
	if self.treeFxConn then
		self.treeFxConn:Disconnect()
		self.treeFxConn = nil
	end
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
