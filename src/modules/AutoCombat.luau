--[[
	AutoCombat Module v3.4 — Smart Skills + Step-Down Mastery Ring + Goal-Driven Combat
	- Exact WeaponClient unlock check: WeaponMenu.LevelOf(LocalPlayer, weaponId) >= WeaponConfig.AbilityById[ab.Id].Level
	  (casts ALL unlocked skills #4 -> #3 -> #2 -> #1 properly, never stuck on M1 click!)
	- Exact FistSkillConfig levels: Strike=Lv2 (Charge=1.0s), Storm=Lv3, Haki=Lv4
	- Auto Mastery-10 Fast-Farm: if equipped weapon Mastery < 10, rotates through Step-Down Ring (highest-2 down 6 planets, e.g. 8->7->6->5->4->3)
	- Goal-driven coordination with AutoTrain via Orchestrator:decideGoal() (no blind timer interrupting kills!)
	- Never switches your equipped weapon!
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)
local WeaponCatalog = require(script.Parent.Parent.core.WeaponCatalog)

local LocalPlayer = Players.LocalPlayer

local AutoCombat = {}
AutoCombat.__index = AutoCombat

local DEFAULT_CONFIG = {
	ENABLED = false,
	AUTO_TRAVEL = true,
	TRAVEL_MODE = "Push",
	AUTO_SKILLS = true,
	AUTO_MASTERY_FARM = true,
	AUTO_BAG_ORE = true,
	AUTO_DASH_PUNCH = true,
	AUTO_ARTILLERY = true,
	SMART_GOAL = true,
}

local RAY_OFFSETS = {
	Vector3.new(0, 0, 0),
	Vector3.new(0, 0.35, 0),
	Vector3.new(0, -0.35, 0),
	Vector3.new(0.35, 0, 0),
	Vector3.new(-0.35, 0, 0),
	Vector3.new(0, 0, 0.35),
	Vector3.new(0, 0, -0.35),
}

function AutoCombat.new(orchestrator, overrides)
	local cfg = {}
	for k, v in pairs(DEFAULT_CONFIG) do
		cfg[k] = v
	end
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include

	return setmetatable({
		orch = orchestrator,
		config = cfg,
		rayParams = rayParams,
		lastPunchAt = 0,
		lastDashAt = 0,
		lastTravelAt = 0,
		lastArtilleryAt = 0,
		tiltSign = 1,
		fistStrikeBusyUntil = 0,
		channelBusyUntil = 0,
		lastSukunaForm = 0,
		skillCooldowns = {},
		ringCursor = 1,
		easyRingCursor = 1,
		lastSkillCast = "-",
		lastSkillLogged = "",
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoCombat)
end

function AutoCombat:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoCombat:isPlanetAlive(planetId)
	local planets = workspace:FindFirstChild("Planets")
	local p = planets and planets:FindFirstChild(planetId)
	if not p then
		return nil -- Not loaded in workspace yet (we haven't warped there yet)
	end
	if p:GetAttribute("Obliterated") == true then
		return false
	end
	local regrowAt = tonumber(p:GetAttribute("RegrowAt")) or 0
	if regrowAt > workspace:GetServerTimeNow() then
		return false
	end
	return true
end

-- Step-Down Rotation Ring helper (shared by both Mastery Fast-Farm & Candy Crash!)
-- Cycles highest-2 -> highest-3 -> ... -> highest-7 so #1 in ring regrows (~10s) by the time #6 finishes!
function AutoCombat:runStepDownRingTick(labelPrefix, allowArtillery)
	local ring = self.orch:getStepDownRing(2, 6)
	if #ring == 0 then
		self:setStatus(labelPrefix .. ": ไม่พบรายการดาว")
		task.wait(0.5)
		return
	end

	if self.ringCursor > #ring then
		self.ringCursor = 1
	end

	-- Advance cursor past any planet known to be Obliterated / Regrowing
	local chosen = ring[self.ringCursor]
	for _ = 1, #ring do
		local cand = ring[self.ringCursor]
		local alive = self:isPlanetAlive(cand.Id)
		if alive ~= false then
			chosen = cand
			break
		end
		self.ringCursor = (self.ringCursor % #ring) + 1
	end

	local curPid = self.orch:getCurrentPlanetId()
	local shipTravel = Utils.getRemote("ShipTravel")
	if curPid ~= chosen.Id and shipTravel then
		if (os.clock() - self.lastTravelAt) >= 1.4 then
			self.lastTravelAt = os.clock()
			self:setStatus(string.format("%s: วาร์ปไป %s (วงวน %d/%d)...", labelPrefix, tostring(chosen.Name or chosen.Id), self.ringCursor, #ring))
			pcall(function()
				shipTravel:InvokeServer(chosen.Id)
			end)
			task.wait(0.7)
			return
		end
	end

	local planetObj, pid, center, radius = self:findLoadedPlanet(chosen.Id)
	if not planetObj or not pid or not center or not radius then
		-- If our target planet is obliterated/regrowing, immediately rotate to next planet down!
		if self:isPlanetAlive(chosen.Id) == false and #ring > 1 then
			self.ringCursor = (self.ringCursor % #ring) + 1
			task.wait(0.15)
			return
		end
		self:setStatus(string.format("%s: รอดาว %s โหลด...", labelPrefix, tostring(chosen.Name or chosen.Id)))
		task.wait(0.35)
		return
	end

	local hitPos, approachDir = self:raycastPlanetRock(center, radius, false)
	self:positionAtRock(center, radius, hitPos, approachDir)
	self:fireCombatSuite(pid, hitPos, allowArtillery)

	local hp = tonumber(planetObj:GetAttribute("Health")) or 0
	local hpMax = tonumber(planetObj:GetAttribute("HealthMax")) or 1
	local pct = math.clamp((hp / math.max(1, hpMax)) * 100, 0, 100)
	self:setStatus(string.format("%s: %s (HP %.0f%% · วงวน %d/%d)", labelPrefix, tostring(chosen.Name or pid), pct, self.ringCursor, #ring))
end

-- Fast Easy-Planet Rotation Ring for Snow Blast (:15):
-- Game pays FLAT 30 Snowflakes per planet destroyed (SugarRushConfig.Pay.Destroy = 30)!
-- Cycles Planets #1..#10 (Mercury..Wyrmforge) using M1 ONLY (zero slow skill animations / DashPunch!).
function AutoCombat:runFastEasyRingTick(labelPrefix)
	local pc = Utils.getShared("PlanetConfig")
	if not pc or type(pc.Planets) ~= "table" or #pc.Planets == 0 then
		self:setStatus(labelPrefix .. ": ไม่พบรายการดาว")
		task.wait(0.35)
		return
	end

	-- Collect up to the first 10 unlocked easy planets (enough that #1 regrows in 10s while clearing #2..#10!)
	local ring = {}
	local maxCount = math.min(10, #pc.Planets)
	for idx = 1, maxCount do
		local def = pc.Planets[idx]
		local okU, unlocked = true, true
		if pc.Unlocked then
			okU, unlocked = pcall(pc.Unlocked, LocalPlayer, def)
		end
		if okU and unlocked == true then
			table.insert(ring, def)
		end
	end
	if #ring == 0 then
		ring[1] = pc.Planets[1]
	end

	if self.easyRingCursor > #ring then
		self.easyRingCursor = 1
	end

	local chosen = ring[self.easyRingCursor]
	for _ = 1, #ring do
		local cand = ring[self.easyRingCursor]
		local alive = self:isPlanetAlive(cand.Id)
		if alive ~= false then
			chosen = cand
			break
		end
		self.easyRingCursor = (self.easyRingCursor % #ring) + 1
	end

	local curPid = self.orch:getCurrentPlanetId()
	local shipTravel = Utils.getRemote("ShipTravel")
	if curPid ~= chosen.Id and shipTravel then
		if (os.clock() - self.lastTravelAt) >= 0.85 then
			self.lastTravelAt = os.clock()
			self:setStatus(string.format("%s: วาร์ปไป %s (ดาวง่าย %d/%d)...", labelPrefix, tostring(chosen.Name or chosen.Id), self.easyRingCursor, #ring))
			pcall(function()
				shipTravel:InvokeServer(chosen.Id)
			end)
			task.wait(0.45)
			return
		end
	end

	local planetObj, pid, center, radius = self:findLoadedPlanet(chosen.Id)
	if not planetObj or not pid or not center or not radius then
		if self:isPlanetAlive(chosen.Id) == false and #ring > 1 then
			self.easyRingCursor = (self.easyRingCursor % #ring) + 1
			task.wait(0.08)
			return
		end
		self:setStatus(string.format("%s: รอดาว %s โหลด...", labelPrefix, tostring(chosen.Name or chosen.Id)))
		task.wait(0.25)
		return
	end

	local hitPos, approachDir = self:raycastPlanetRock(center, radius, false)
	self:positionAtRock(center, radius, hitPos, approachDir)
	-- basicOnly = true: M1 ONLY (no slow skill animations, no DashPunch charge, no Artillery!)
	self:fireCombatSuite(pid, hitPos, false, true)

	local hp = tonumber(planetObj:GetAttribute("Health")) or 0
	local hpMax = tonumber(planetObj:GetAttribute("HealthMax")) or 1
	local pct = math.clamp((hp / math.max(1, hpMax)) * 100, 0, 100)
	if planetObj:GetAttribute("Obliterated") == true or hp <= 0 then
		self.easyRingCursor = (self.easyRingCursor % #ring) + 1
	end
	self:setStatus(string.format("%s: %s (HP %.0f%% · M1 ล้วน %d/%d)", labelPrefix, tostring(chosen.Name or pid), pct, self.easyRingCursor, #ring))
end

function AutoCombat:getDesiredPlanet()
	local _, _, highestUnlocked, nextUnoblit, bestByPower = self.orch:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	local recMap = (pc and type(pc.Recommended) == "table") and pc.Recommended or nil
	local power = self.orch:getPower()

	if self.config.TRAVEL_MODE == "Push" then
		if nextUnoblit then
			local rec = recMap and tonumber(recMap[nextUnoblit.Id]) or 0
			if power >= rec * 0.25 or not bestByPower then
				return nextUnoblit
			end
		end
		return bestByPower or highestUnlocked
	elseif self.config.TRAVEL_MODE == "Farm" then
		return bestByPower or highestUnlocked
	end
	local curId = self.orch:getCurrentPlanetId()
	if curId and pc and pc.ById then
		return pc.ById[curId]
	end
	return highestUnlocked
end

function AutoCombat:findLoadedPlanet(preferId)
	local planets = workspace:FindFirstChild("Planets")
	if not planets then
		return nil, nil, nil, nil
	end

	local function readPlanet(p)
		local pid = p:GetAttribute("PlanetId")
		local center = p:GetAttribute("Center")
		local radius = p:GetAttribute("RadiusStuds")
		if type(pid) ~= "string" or typeof(center) ~= "Vector3" or type(radius) ~= "number" then
			return false, nil, nil, nil
		end
		if pid == "Raid" then
			return false, nil, nil, nil
		end
		if p:GetAttribute("Obliterated") == true then
			return false, nil, nil, nil
		end
		if p:GetAttribute("Look") ~= nil and p:GetAttribute("Loaded") ~= true then
			return false, nil, nil, nil
		end
		return true, pid, center, radius
	end

	if preferId then
		local direct = planets:FindFirstChild(preferId)
		if direct then
			local ok, pid, c, r = readPlanet(direct)
			if ok then
				return direct, pid, c, r
			end
			-- Strict lock: if our requested planet exists in workspace but is Obliterated/Regrowing,
			-- DO NOT jump across space to another random planet (prevents Gameplay Paused streaming freezes!)
			return nil, nil, nil, nil
		end
	end

	local _, _, hrp = Utils.getCharParts()
	local bestP = nil
	local bestId = nil
	local bestC = nil
	local bestR = nil
	local bestDist = math.huge

	for _, child in ipairs(planets:GetChildren()) do
		local ok, pid, c, r = readPlanet(child)
		if ok and c then
			local d = hrp and (c - hrp.Position).Magnitude or 0
			if d < bestDist then
				bestDist = d
				bestP = child
				bestId = pid
				bestC = c
				bestR = r
			end
		end
	end
	return bestP, bestId, bestC, bestR
end

function AutoCombat:raycastPlanetRock(center, radius, includeDrones, preferDir)
	local planets = workspace:FindFirstChild("Planets")
	local filter = { workspace.Terrain }
	if planets then
		table.insert(filter, planets)
	end
	if includeDrones then
		local raidFx = workspace:FindFirstChild("RaidFx")
		local drones = raidFx and raidFx:FindFirstChild("Drones")
		if drones then
			table.insert(filter, drones)
		end
	end
	self.rayParams.FilterDescendantsInstances = filter

	local _, _, hrp = Utils.getCharParts()
	local approachDir = Vector3.new(0, 0.35, 1).Unit
	if typeof(preferDir) == "Vector3" and preferDir.Magnitude > 0.01 then
		approachDir = preferDir.Unit
	elseif hrp then
		local delta = hrp.Position - center
		if delta.Magnitude > 4 then
			approachDir = delta.Unit
		end
	end

	local castOrigin = center + approachDir * (radius + 60)
	local castLen = radius * 2.2 + 120

	for _, off in ipairs(RAY_OFFSETS) do
		local target = center + off * (radius * 0.55)
		local dir = (target - castOrigin)
		if dir.Magnitude > 0.1 then
			local result = workspace:Raycast(castOrigin, dir.Unit * castLen, self.rayParams)
			if result and result.Position then
				if (result.Position - center).Magnitude <= radius + 40 then
					return result.Position, approachDir
				end
			end
		end
	end

	-- Top-down secondary probe if side was carved hollow
	local topOrigin = center + Vector3.new(0, radius + 60, 0)
	local topRes = workspace:Raycast(topOrigin, Vector3.new(0, -1, 0) * castLen, self.rayParams)
	if topRes and topRes.Position and (topRes.Position - center).Magnitude <= radius + 40 then
		return topRes.Position, Vector3.new(0, 1, 0)
	end

	local fallbackHit = center + approachDir * math.max(4, radius * 0.40)
	return fallbackHit, approachDir
end

function AutoCombat:positionAtRock(center, radius, hitPos, approachDir)
	local hoverDist = math.clamp(radius * 0.22, 18, 36)
	local outDir = (hitPos - center)
	if outDir.Magnitude < 1 then
		outDir = approachDir
	else
		outDir = outDir.Unit
	end
	local hoverPos = hitPos + outDir * hoverDist
	Utils.hoverAtTarget(hoverPos, hitPos)
	return hoverPos
end

function AutoCombat:getActiveWeaponStyle()
	local curWeapon = LocalPlayer:GetAttribute("Weapon")
	if type(curWeapon) ~= "string" or curWeapon == "" then
		return nil, nil
	end
	local sukunaForm = tonumber(LocalPlayer:GetAttribute("SukunaForm")) or 1
	local wc = Utils.getShared("WeaponConfig")
	if wc and type(wc.ById) == "table" then
		local def = wc.ById[curWeapon]
		if def then
			if def.Forms then
				local formDef = def.Forms[sukunaForm]
				if formDef then
					return curWeapon, formDef
				end
			end
			return curWeapon, def
		end
	end
	-- Zero-require built-in catalog fallback (all 21 weapons + 3 Sukuna forms!)
	local fallbackDef = WeaponCatalog.getStyle(curWeapon, sukunaForm)
	return curWeapon, fallbackDef
end

function AutoCombat:recordSkillCast(weaponName, skillId, playerLv, reqLv)
	self.lastSkillCast = tostring(skillId)
	local tag = tostring(weaponName) .. ":" .. tostring(skillId)
	if self.lastSkillLogged ~= tag then
		self.lastSkillLogged = tag
		print(string.format("[AutoCombat v3.5] Cast %s -> %s (Lv %d/%d)", tostring(weaponName), tostring(skillId), tonumber(playerLv) or 1, tonumber(reqLv) or 1))
	end
end

function AutoCombat:fireCombatSuite(planetId, hitPos, allowArtillery, basicOnly)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local char, _, hrp = Utils.getCharParts()
	if not char or not hrp then
		return
	end

	local cam = workspace.CurrentCamera
	local baseRight = cam and cam.CFrame.RightVector or hrp.CFrame.RightVector
	local baseUp = cam and cam.CFrame.UpVector or hrp.CFrame.UpVector

	local upgradeConfig = Utils.getShared("UpgradeConfig")
	local cdMult = 1
	local atkMult = 1
	if upgradeConfig and upgradeConfig.Get then
		local okC, valC = pcall(upgradeConfig.Get, LocalPlayer, "Cooldown")
		if okC and type(valC) == "number" then
			cdMult = valC
		end
		local okA, valA = pcall(upgradeConfig.Get, LocalPlayer, "Attack")
		if okA and type(valA) == "number" then
			atkMult = valA
		end
	end

	local weaponId, styleDef = self:getActiveWeaponStyle()

	-- 1. Legal Punch Cadence (ONLY when Fist or styleDef.Punches == true)
	local shouldPunch = (weaponId == nil) or (styleDef ~= nil and styleDef.Punches == true)
	if shouldPunch then
		local trainConfig = Utils.getShared("TrainConfig")
		local baseCd = (trainConfig and trainConfig.PunchCooldown) or 0.35
		local punchGap = math.max(0.14, baseCd * atkMult)
		local punchRemote = Utils.getRemote("Punch")
		local fistBusy = tonumber(char:GetAttribute("FistBusy")) or 0
		if punchRemote and now >= fistBusy and (now - self.lastPunchAt) >= punchGap then
			self.lastPunchAt = now
			pcall(function()
				punchRemote:FireServer(planetId, hitPos)
			end)
		end
	end

	-- FAST M1-ONLY MODE (used during Snow Blast event: 0 slow skill animations, max planets/min!)
	if basicOnly == true then
		if shouldPunch then
			return
		end
		local weaponUse = Utils.getRemote("WeaponUse")
		if weaponUse and weaponId ~= nil and styleDef and type(styleDef.Abilities) == "table" then
			local m1 = styleDef.Abilities[1]
			if type(m1) == "table" and type(m1.Id) == "string" then
				local sBusy = (weaponId == "Sukuna") and (tonumber(LocalPlayer:GetAttribute("SukunaBusy")) or 0) or 0
				if serverNow >= sBusy then
					local cdKey = m1.CooldownKey or m1.Id
					local baseCd = tonumber(m1.Cooldown) or 0.40
					local effCd = math.max(0.18, baseCd * atkMult)
					if (now - (self.skillCooldowns[cdKey] or 0)) >= effCd then
						self.skillCooldowns[cdKey] = now
						self:recordSkillCast(weaponId, m1.Id, 1, 1)
						pcall(function()
							weaponUse:FireServer(m1.Id, planetId, hitPos, baseRight)
						end)
					end
				end
			end
		end
		return
	end

	-- 2. Fist Skills (exact FistSkillConfig: Strike=Lv2 Charge=1s, Storm=Lv3, Haki=Lv4)
	if self.config.AUTO_SKILLS and weaponId == nil then
		local fistSkill = Utils.getRemote("FistSkill")
		local fsc = Utils.getShared("FistSkillConfig")
		if fistSkill then
			local fistLv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_Fist")) or 1
			local lvById = (fsc and fsc.LevelById) or { Strike = 2, Storm = 3, Haki = 4 }
			local byId = (fsc and fsc.ById) or {}
			local fistBusy = tonumber(char:GetAttribute("FistBusy")) or 0

			if now >= fistBusy and now >= self.fistStrikeBusyUntil then
				local hakiReq = tonumber(lvById.Haki) or 4
				local hakiUntil = tonumber(LocalPlayer:GetAttribute("HakiUntil")) or 0
				local hakiCd = ((byId.Haki and byId.Haki.Cooldown) or 120) * cdMult

				local stormReq = tonumber(lvById.Storm) or 3
				local stormCd = ((byId.Storm and byId.Storm.Cooldown) or 24) * cdMult

				local strikeReq = tonumber(lvById.Strike) or 2
				local strikeCd = ((byId.Strike and byId.Strike.Cooldown) or 18) * cdMult
				local chargeTime = (fsc and fsc.Strike and fsc.Strike.Charge) or 1.0

				if fistLv >= hakiReq and hakiUntil <= serverNow + 1 and (now - (self.skillCooldowns["Fist_Haki"] or 0)) >= hakiCd then
					self.skillCooldowns["Fist_Haki"] = now
					self:recordSkillCast("Fist", "Haki", fistLv, hakiReq)
					pcall(function()
						fistSkill:FireServer("Haki")
					end)
				elseif fistLv >= stormReq and (now - (self.skillCooldowns["Fist_Storm"] or 0)) >= stormCd then
					self.skillCooldowns["Fist_Storm"] = now
					self:recordSkillCast("Fist", "Storm", fistLv, stormReq)
					pcall(function()
						fistSkill:FireServer("Storm", planetId, hitPos)
					end)
				elseif fistLv >= strikeReq and (now - (self.skillCooldowns["Fist_Strike"] or 0)) >= strikeCd then
					self.skillCooldowns["Fist_Strike"] = now
					self.fistStrikeBusyUntil = now + chargeTime + 0.45
					self:recordSkillCast("Fist", "Strike", fistLv, strikeReq)
					pcall(function()
						fistSkill:FireServer("Charge")
					end)
					task.delay(chargeTime, function()
						if self.running then
							local fs = Utils.getRemote("FistSkill")
							if fs then
								pcall(function()
									fs:FireServer("Strike", planetId, hitPos)
								end)
							end
						end
					end)
				end
			end
		end
	end

	-- 3. Equipped Weapon Skills (EXACT WeaponClient L2123 check: WeaponMenu.LevelOf >= WeaponConfig.AbilityById[ab.Id].Level!)
	local sukunaBusyActive = false
	if weaponId == "Sukuna" then
		local sBusy = tonumber(LocalPlayer:GetAttribute("SukunaBusy")) or 0
		if serverNow < sBusy then
			sukunaBusyActive = true
		end
		local curForm = tonumber(LocalPlayer:GetAttribute("SukunaForm")) or 1
		if self.lastSukunaForm ~= curForm then
			self.lastSukunaForm = curForm
			self.skillCooldowns["SukunaSlot1"] = 0
		end
	end

	if self.config.AUTO_SKILLS and weaponId ~= nil and styleDef and type(styleDef.Abilities) == "table" and now >= self.channelBusyUntil and not sukunaBusyActive then
		local weaponUse = Utils.getRemote("WeaponUse")
		local weaponAim = Utils.getRemote("WeaponAim")
		local weaponMenu = Utils.getShared("WeaponMenu")
		local weaponConfig = Utils.getShared("WeaponConfig")

		if weaponUse then
			local styleId = styleDef.Id or weaponId
			local playerLv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_" .. tostring(styleId))) or 1
			if weaponMenu and weaponMenu.LevelOf then
				local okL, valL = pcall(weaponMenu.LevelOf, LocalPlayer, styleId)
				if okL and type(valL) == "number" then
					playerLv = valL
				end
			end

			-- Build smart priority list:
			-- For Sukuna when Grade < 6, prioritize unlanded skills (slots 1–3 of current form) to reach Grade S! and unlock MalevolentShrine!
			local castOrder = {}
			if styleId == "Sukuna" and (tonumber(LocalPlayer:GetAttribute("SukunaGrade")) or 0) < 6 then
				local curForm = tonumber(LocalPlayer:GetAttribute("SukunaForm")) or 1
				local skillsMask = tonumber(LocalPlayer:GetAttribute("SukunaSkills")) or 0
				local unlanded = {}
				local rest = {}
				for idx = #styleDef.Abilities, 1, -1 do
					local ab = styleDef.Abilities[idx]
					local placed = false
					if idx >= 1 and idx <= 3 and type(ab) == "table" and ab.Form == curForm then
						local bitIdx = (curForm - 1) * 3 + (idx - 1)
						local landed = false
						if bit32 and bit32.btest and bit32.lshift then
							landed = bit32.btest(skillsMask, bit32.lshift(1, bitIdx))
						else
							landed = (math.floor(skillsMask / (2 ^ bitIdx)) % 2) == 1
						end
						if not landed then
							table.insert(unlanded, idx)
							placed = true
						end
					end
					if not placed then
						table.insert(rest, idx)
					end
				end
				-- Always try MalevolentShrine/Fuga (indices 6,5) first if ready, then unlanded Grade skills, then strongest remaining
				for _, idx in ipairs(rest) do
					if idx >= 5 then
						table.insert(castOrder, idx)
					end
				end
				for _, idx in ipairs(unlanded) do
					table.insert(castOrder, idx)
				end
				for _, idx in ipairs(rest) do
					if idx < 5 then
						table.insert(castOrder, idx)
					end
				end
			else
				for idx = #styleDef.Abilities, 1, -1 do
					table.insert(castOrder, idx)
				end
			end

			for _, idx in ipairs(castOrder) do
				local ab = styleDef.Abilities[idx]
				if type(ab) == "table" and type(ab.Id) == "string" then
					local abMeta = (weaponConfig and weaponConfig.AbilityById) and weaponConfig.AbilityById[ab.Id] or nil
					local reqLevel = (abMeta and tonumber(abMeta.Level)) or tonumber(ab.Level) or idx
					local formOk = (ab.Form == nil) or (LocalPlayer:GetAttribute("SukunaForm") == ab.Form)

					-- Special Sukuna MalevolentShrine check (requires SukunaGrade == 6)
					local gradeOk = true
					if ab.Id == "MalevolentShrine" and (tonumber(LocalPlayer:GetAttribute("SukunaGrade")) or 0) < 6 then
						gradeOk = false
					end

					if playerLv >= reqLevel and formOk and gradeOk then
						local cdKey = ab.CooldownKey or ab.Id
						local hasReadyAttr = (type(ab.ReadyAttribute) == "string")
						local readyAt = 0
						if hasReadyAttr then
							readyAt = tonumber(LocalPlayer:GetAttribute(ab.ReadyAttribute)) or 0
						end
						local baseSkillCd = tonumber(ab.Cooldown) or 1.0
						if ab.SmallCooldown and LocalPlayer:GetAttribute("TitanForm") ~= true then
							baseSkillCd = tonumber(ab.SmallCooldown) or baseSkillCd
						end
						-- For server-clock ReadyAttribute skills (Fuga / MalevolentShrine), use a short 1.2s retry debounce
						-- instead of locking out for 60-120s if a cast was dropped!
						local effCd
						if hasReadyAttr then
							effCd = 1.2
						else
							local mult = (idx == 1 and not styleDef.Punches) and atkMult or cdMult
							effCd = math.max(0.22, baseSkillCd * mult)
						end
						local localReady = (now - (self.skillCooldowns[cdKey] or 0)) >= effCd

						if serverNow >= readyAt and localReady then
							local pat = type(ab.Pattern) == "table" and ab.Pattern or nil
							local kind = (pat and pat.Kind) or ab.Kind
							local isChannel = (pat and pat.Channel == true) or (ab.Channel == true)

							if kind == "Form" then
								if not (weaponId == "Titan" and LocalPlayer:GetAttribute("TitanForm") == true) then
									self.skillCooldowns[cdKey] = now
									self:recordSkillCast(weaponId, ab.Id, playerLv, reqLevel)
									pcall(function()
										weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
									end)
									break
								end
							elseif kind == "Haki" then
								self.skillCooldowns[cdKey] = now
								self:recordSkillCast(weaponId, ab.Id, playerLv, reqLevel)
								pcall(function()
									weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
								end)
								break
							elseif kind == "Clone" then
								local curClones = tonumber(LocalPlayer:GetAttribute("WukongClones")) or 0
								local maxClones = (weaponConfig and weaponConfig.Wukong and weaponConfig.Wukong.Clone and weaponConfig.Wukong.Clone.Max) or 3
								if curClones < maxClones then
									self.skillCooldowns[cdKey] = now
									self:recordSkillCast(weaponId, ab.Id, playerLv, reqLevel)
									pcall(function()
										weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
									end)
									break
								end
							else
								local rightVec = baseRight
								if ab.Tilt then
									self.tiltSign = -self.tiltSign
									rightVec = (baseRight * self.tiltSign + baseUp * 0.55).Unit
								end
								self.skillCooldowns[cdKey] = now
								self:recordSkillCast(weaponId, ab.Id, playerLv, reqLevel)
								pcall(function()
									weaponUse:FireServer(ab.Id, planetId, hitPos, rightVec)
								end)

								if isChannel then
									local dur = math.clamp((pat and tonumber(pat.Start) or 0.3) + (pat and tonumber(pat.Duration) or 2.0), 0.8, 3.5)
									self.channelBusyUntil = now + dur
									local abId = ab.Id
									task.spawn(function()
										local tEnd = os.clock() + dur
										while self.running and os.clock() < tEnd do
											if weaponAim then
												pcall(function()
													weaponAim:FireServer(planetId, hitPos)
												end)
											end
											task.wait(0.25)
										end
										local wu = Utils.getRemote("WeaponUse")
										if wu then
											pcall(function()
												wu:FireServer(abId, "Release")
											end)
										end
									end)
								end
								break
							end
						end
					end
				end
			end
		end
	end

	-- 4. Dash Punch burst (exact DashPunchClient protocol: Charge -> wait >= MinDash -> Boost (Q) -> Hit(planetId, freshHitPos, strikeTime=0.20))
	local dashPunch = Utils.getRemote("DashPunch")
	if self.config.AUTO_DASH_PUNCH and dashPunch and not sukunaBusyActive and (now - self.lastDashAt) >= 4.5 then
		self.lastDashAt = now
		local targetPid = planetId
		local fallbackHit = hitPos
		task.spawn(function()
			local dp = Utils.getRemote("DashPunch")
			if not dp or not self.running then
				return
			end
			pcall(function()
				dp:FireServer("Charge")
			end)
			-- Must wait >= DashPunchConfig.MinCharge (0.35s); 0.95s clears MinDash (0.90s) for Tier-2 Charged Dash Punch!
			task.wait(0.95)
			if not self.running then
				return
			end
			local dp2 = Utils.getRemote("DashPunch")
			if not dp2 then
				return
			end
			-- Abort cleanly if switched back to ship / Train (e.g. Rank Up triggered mid-charge!)
			local ownerNow = self.orch.activeOwner
			if (ownerNow ~= "Combat" and ownerNow ~= "CandyCrash" and ownerNow ~= "Raid") or Utils.isAboardShip() then
				pcall(function()
					dp2:FireServer("Cancel")
				end)
				return
			end
			pcall(function()
				dp2:FireServer("Boost")
			end)
			task.wait(0.20)
			if not self.running then
				return
			end
			local ownerHit = self.orch.activeOwner
			if (ownerHit ~= "Combat" and ownerHit ~= "CandyCrash" and ownerHit ~= "Raid") or Utils.isAboardShip() then
				pcall(function()
					dp2:FireServer("Cancel")
				end)
				return
			end
			local pModel, _, pCenter, pRadius = self:findLoadedPlanet(targetPid)
			if not pModel or not pCenter then
				pcall(function()
					dp2:FireServer("Cancel")
				end)
				return
			end
			local freshHit = self:raycastPlanetRock(pCenter, pRadius or 40, false) or fallbackHit
			-- v2 DashPunchClient protocol: 4th arg = StrikeTime (0.20 for Tier 2), 5th arg = Way unit vector!
			local _, _, curHrp = Utils.getCharParts()
			local wayVec = Vector3.new(0, 0, -1)
			if curHrp then
				local d = freshHit - curHrp.Position
				if d.Magnitude > 0.1 then
					wayVec = d.Unit
				end
			end
			local dpCfg = Utils.getShared("DashPunchConfig")
			local strikeTime = (dpCfg and type(dpCfg.Strike2) == "number") and dpCfg.Strike2 or 0.20
			pcall(function()
				dp2:FireServer("Hit", targetPid, freshHit, strikeTime, wayVec)
			end)
		end)
	end

	-- 5. Ship Artillery (skipped during Mastery farm because auto/cannon/turret kills don't award Mastery!)
	if allowArtillery ~= false and self.config.AUTO_ARTILLERY and (now - self.lastArtilleryAt) >= 5.0 then
		self.lastArtilleryAt = now
		local ship = Utils.getMyShip()
		local shipLv = self.orch:getShipLevel()
		local cannonFire = Utils.getRemote("CannonFire")
		local turretFire = Utils.getRemote("TurretFire")
		if ship and shipLv >= 3 and cannonFire then
			local readyAt = tonumber(ship:GetAttribute("CannonReadyAt")) or 0
			if serverNow >= readyAt then
				pcall(function()
					cannonFire:InvokeServer(planetId, hitPos)
				end)
			end
		end
		if ship and shipLv >= 5 and turretFire then
			local readyAt = tonumber(ship:GetAttribute("TurretReadyAt")) or 0
			if serverNow >= readyAt then
				pcall(function()
					turretFire:InvokeServer()
				end)
			end
		end
	end
end

function AutoCombat:stepLoop()
	if not self.config.ENABLED then
		self.orch:release("Combat")
		task.wait(0.4)
		return
	end

	if not self.orch:canRun("Combat", self.orch.PRIORITY.COMBAT) then
		self:setStatus("พักชั่วคราว (" .. self.orch:getOwnerLabel() .. ")")
		task.wait(0.35)
		return
	end

	-- Goal-driven arbitration with AutoTrain
	local goal, goalPlanet = "Combat", nil
	if self.config.SMART_GOAL then
		goal, goalPlanet = self.orch:decideGoal()
		if goal == "Train" then
			self.orch:release("Combat")
			self:setStatus("พักให้ซ้อมหมัด: " .. tostring(self.orch.currentGoalLabel))
			task.wait(0.45)
			return
		end
	end

	if not self.orch:claim("Combat", self.orch.PRIORITY.COMBAT) then
		task.wait(0.3)
		return
	end

	if LocalPlayer:GetAttribute("TrainingBar") ~= nil then
		self.orch:stopTrainingSafely()
		task.wait(0.18)
	end
	self.orch:equipStoneFor("Combat")

	-- Mastery Fast-Farm Mode: uses the exact same Step-Down Rotation Ring (highest-2..highest-7)!
	if goal == "Mastery" then
		local wId, _, curM, capM = self.orch:getEquippedMasteryInfo()
		self:runStepDownRingTick(string.format("🔥 Mastery %s (%d/%d)", wId, curM, capM), false)
		task.wait(0.16)
		return
	end

	local desired = goalPlanet or self:getDesiredPlanet()
	local curPid = self.orch:getCurrentPlanetId()
	local shipTravel = Utils.getRemote("ShipTravel")
	if self.config.AUTO_TRAVEL and desired and desired.Id and curPid ~= desired.Id and shipTravel then
		local now = os.clock()
		if (now - self.lastTravelAt) >= 3.5 then
			self.lastTravelAt = now
			self:setStatus("กำลังวาร์ปยานไปดาว " .. tostring(desired.Name or desired.Id) .. "...")
			pcall(function()
				shipTravel:InvokeServer(desired.Id)
			end)
			task.wait(0.9)
			return
		end
	end

	local preferId = desired and desired.Id or curPid
	local planetObj, pid, center, radius = self:findLoadedPlanet(preferId)
	if not planetObj or not pid or not center or not radius then
		self:setStatus("รอดาวโหลด / เกิดใหม่...")
		task.wait(0.45)
		return
	end

	local hp = tonumber(planetObj:GetAttribute("Health")) or 0
	local hpMax = tonumber(planetObj:GetAttribute("HealthMax")) or 1
	local pct = math.clamp((hp / math.max(1, hpMax)) * 100, 0, 100)
	local worthArtillery = (goal == "PushPlanet") and (pct > 45)

	local hitPos, approachDir = self:raycastPlanetRock(center, radius, false)
	self:positionAtRock(center, radius, hitPos, approachDir)
	self:fireCombatSuite(pid, hitPos, worthArtillery)

	local wName = tostring(LocalPlayer:GetAttribute("Weapon") or "Fist")
	self:setStatus(string.format("ตีดาว %s (HP %.0f%%) · ใช้ %s", pid, pct, wName))
	task.wait(0.16)
end

function AutoCombat:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState then
		self.orch:release("Combat")
		self:setStatus("ปิดอยู่")
	else
		self.ringCursor = 1
		self:setStatus("กำลังประเมินเป้าหมายตีดาว...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoCombat:isEnabled()
	return self.config.ENABLED
end

function AutoCombat:mountTab(page, palette, onStateChanged)
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 58),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local targetLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Target: - · Mastery: -",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 27),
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

	local r1 = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r1)
	local travelBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, travelBtn)
	local modeBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.Gold }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, modeBtn)

	local r2 = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r2)
	local skillBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, skillBtn)
	local masteryBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, masteryBtn)

	local r3 = make("Frame", { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r3)
	local dashBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, dashBtn)
	local artBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, artBtn)

	local r4 = make("Frame", { LayoutOrder = 6, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r4)
	local goalBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r4)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, goalBtn)
	local bagOreBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r4)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, bagOreBtn)

	local returnBtn = make("TextButton", { LayoutOrder = 7, Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, Font = Enum.Font.GothamBold, Text = "🚀 กลับยานตอนนี้", TextSize = 11, TextColor3 = palette.TextMain }, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, returnBtn)

	make("TextLabel", {
		LayoutOrder = 8,
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "กดสกิลครบทุกช่องตามเลเวลปลดจริง + ถ้า Mastery < 10 จะวนดาวถอย 2 ขั้น (เช่น 8→7→6→5→4→3) จนเต็ม 10 ให้ก่อน",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, travelBtn.Activated:Connect(function()
		self.config.AUTO_TRAVEL = not self.config.AUTO_TRAVEL
		onStateChanged()
	end))
	table.insert(self.connections, modeBtn.Activated:Connect(function()
		local order = { "Push", "Farm", "Stay" }
		local idx = table.find(order, self.config.TRAVEL_MODE) or 1
		self.config.TRAVEL_MODE = order[(idx % #order) + 1]
		onStateChanged()
	end))
	table.insert(self.connections, skillBtn.Activated:Connect(function()
		self.config.AUTO_SKILLS = not self.config.AUTO_SKILLS
		onStateChanged()
	end))
	table.insert(self.connections, masteryBtn.Activated:Connect(function()
		self.config.AUTO_MASTERY_FARM = not self.config.AUTO_MASTERY_FARM
		onStateChanged()
	end))
	table.insert(self.connections, dashBtn.Activated:Connect(function()
		self.config.AUTO_DASH_PUNCH = not self.config.AUTO_DASH_PUNCH
		onStateChanged()
	end))
	table.insert(self.connections, artBtn.Activated:Connect(function()
		self.config.AUTO_ARTILLERY = not self.config.AUTO_ARTILLERY
		onStateChanged()
	end))
	table.insert(self.connections, goalBtn.Activated:Connect(function()
		self.config.SMART_GOAL = not self.config.SMART_GOAL
		onStateChanged()
	end))
	table.insert(self.connections, bagOreBtn.Activated:Connect(function()
		self.config.AUTO_BAG_ORE = not self.config.AUTO_BAG_ORE
		onStateChanged()
	end))
	table.insert(self.connections, returnBtn.Activated:Connect(function()
		Utils.returnToMyShip()
	end))

	return function()
		local desired = self:getDesiredPlanet()
		local dName = desired and tostring(desired.Name or desired.Id) or "-"
		local wId, hasM, curM, capM = self.orch:getEquippedMasteryInfo()
		local wLv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_" .. tostring(wId))) or 1
		local mTxt = hasM and string.format("M%d/%d", curM, capM) or "NoM"
		if wId == "Sukuna" then
			local sForm = tonumber(LocalPlayer:GetAttribute("SukunaForm")) or 1
			local sGrade = tonumber(LocalPlayer:GetAttribute("SukunaGrade")) or 0
			mTxt = string.format("%s · F%d G%d/6", mTxt, sForm, sGrade)
		end
		targetLbl.Text = string.format("%s · %s Lv%d (%s) · Last: %s", dName, wId, wLv, mTxt, tostring(self.lastSkillCast))
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Combat & Planets: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Combat & Planets: ปิดอยู่"
		end

		travelBtn.BackgroundColor3 = self.config.AUTO_TRAVEL and palette.AccentDim or palette.BtnAlt
		travelBtn.Text = self.config.AUTO_TRAVEL and "วาร์ปดาวอัตโนมัติ: เปิด" or "วาร์ปดาว: ปิด"
		modeBtn.Text = "โหมดดาว: " .. self.config.TRAVEL_MODE

		skillBtn.BackgroundColor3 = self.config.AUTO_SKILLS and palette.AccentDim or palette.BtnAlt
		skillBtn.Text = self.config.AUTO_SKILLS and "กดสกิลอัจฉริยะ: เปิด" or "กดสกิล: ปิด"

		masteryBtn.BackgroundColor3 = self.config.AUTO_MASTERY_FARM and palette.AccentDim or palette.BtnAlt
		masteryBtn.Text = self.config.AUTO_MASTERY_FARM and "ฟาร์ม Mastery 10: เปิด" or "Mastery 10: ปิด"

		dashBtn.BackgroundColor3 = self.config.AUTO_DASH_PUNCH and palette.AccentDim or palette.BtnAlt
		dashBtn.Text = self.config.AUTO_DASH_PUNCH and "Dash Punch: เปิด" or "Dash Punch: ปิด"

		artBtn.BackgroundColor3 = self.config.AUTO_ARTILLERY and palette.AccentDim or palette.BtnAlt
		artBtn.Text = self.config.AUTO_ARTILLERY and "ปืนใหญ่/Turret: เปิด" or "ปืนใหญ่/Turret: ปิด"

		goalBtn.BackgroundColor3 = self.config.SMART_GOAL and palette.AccentDim or palette.BtnAlt
		goalBtn.Text = self.config.SMART_GOAL and "แยกซ้อม/ตีดาว: เปิด" or "ตีดาวอย่างเดียว"

		bagOreBtn.BackgroundColor3 = self.config.AUTO_BAG_ORE and palette.AccentDim or palette.BtnAlt
		local stratTag = tostring(self.orch.farmStrategy or "Smart")
		bagOreBtn.Text = self.config.AUTO_BAG_ORE and ("ฟาร์ม Bag (" .. stratTag .. ")") or "ปิดยอด Bag: ปิด"
	end
end

function AutoCombat:start()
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
				warn("[AutoCombat] " .. tostring(err))
				task.wait(1)
			end
		end
	end)
end

function AutoCombat:destroy()
	self.running = false
	self.orch:release("Combat")
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoCombat
