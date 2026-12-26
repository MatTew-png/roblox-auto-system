--[[
	Orchestrator v3.4 — Priority State Machine, Goal-Driven Train/Combat Engine,
	Step-Down Planet Ring (Candy & Mastery), Mastery Telemetry & Stage Presets
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Utils = require(script.Parent.Utils)
local WeaponCatalog = require(script.Parent.WeaponCatalog)

local LocalPlayer = Players.LocalPlayer

local Orchestrator = {}
Orchestrator.__index = Orchestrator

Orchestrator.PRIORITY = {
	IDLE = 0,
	TRAIN = 20,
	COMBAT = 40,
	ROLL = 60,
	CANDY = 80,
	TREE = 95,
	RAID = 100,
	INFINITE = 110,
}

local SHIP_OWNERS = {
	Train = true,
	RollCollect = true,
}

local SPACE_OWNERS = {
	Combat = true,
	Raid = true,
	CandyCrash = true,
	TreeEvent = true,
	Infinite = true,
}

function Orchestrator.new()
	local self = setmetatable({
		activeOwner = nil,
		activePriority = 0,
		ownerSince = 0,

		autopilotEnabled = false,
		antiAfkEnabled = true,
		dynamicStoneSwap = true,
		activePreset = "Mid",
		farmStrategy = "Smart",
		uiTheme = "Stud",
		windTheme = "Dark",
		currentGoalLabel = "Idle",

		-- Live smoothed rate tracking for Break-Even math (Power/s & Ore/s)
		_lastSampleAt = 0,
		_lastPower = 0,
		_lastOre = 0,
		powerRate = 0,
		oreRate = 0,
		oreSampleSeconds = 0,
		_lastFarmedPlanetId = nil,

		raidState = ReplicatedStorage:FindFirstChild("RaidState"),

		lastStoneSwapAt = 0,
		modules = {},
		onChangeCallbacks = {},
		connections = {},
	}, Orchestrator)

	table.insert(self.connections, Utils.attachAntiAFK(function()
		return self.antiAfkEnabled
	end))

	return self
end

function Orchestrator:registerModule(name, mod)
	self.modules[name] = mod
end

function Orchestrator:onChange(cb)
	table.insert(self.onChangeCallbacks, cb)
end

function Orchestrator:notifyChanged()
	for _, cb in ipairs(self.onChangeCallbacks) do
		pcall(cb)
	end
end

function Orchestrator:claim(owner, priority)
	if self.activeOwner == owner then
		self.activePriority = priority
		return true
	end
	if self.activeOwner == nil or priority > self.activePriority then
		local prev = self.activeOwner
		if prev == "Train" and owner ~= "Train" then
			self:stopTrainingSafely()
		end
		if SHIP_OWNERS[owner] and (SPACE_OWNERS[prev] or not Utils.isAboardShip()) then
			Utils.returnToMyShip()
		end
		self.activeOwner = owner
		self.activePriority = priority
		self.ownerSince = os.clock()
		self:notifyChanged()
		return true
	end
	return false
end

function Orchestrator:release(owner)
	if self.activeOwner == owner then
		local wasSpace = SPACE_OWNERS[owner] == true
		self.activeOwner = nil
		self.activePriority = 0
		if wasSpace and not Utils.isAboardShip() then
			Utils.returnToMyShip()
		end
		self:notifyChanged()
	end
end

function Orchestrator:canRun(owner, priority)
	if self.activeOwner == nil or self.activeOwner == owner then
		return true
	end
	return priority > self.activePriority
end

function Orchestrator:getOwnerLabel()
	if not self.activeOwner then
		return "Idle"
	end
	return string.format("%s (P%d)", self.activeOwner, self.activePriority)
end

function Orchestrator:stopTrainingSafely()
	local trainStop = Utils.getRemote("TrainStop")
	if LocalPlayer:GetAttribute("TrainingBar") ~= nil and trainStop then
		pcall(function()
			trainStop:FireServer()
		end)
	end
end

function Orchestrator:getPower()
	local stats = LocalPlayer:FindFirstChild("Stats")
	local pwr = stats and stats:FindFirstChild("Power")
	if pwr and pwr:IsA("NumberValue") then
		return pwr.Value
	end
	return 0
end

function Orchestrator:getOre()
	local stats = LocalPlayer:FindFirstChild("Stats")
	local ore = stats and stats:FindFirstChild("Ore")
	if ore and ore:IsA("NumberValue") then
		return ore.Value
	end
	return 0
end

function Orchestrator:getShards()
	return tonumber(LocalPlayer:GetAttribute("Shards")) or 0
end

function Orchestrator:getCandy()
	return tonumber(LocalPlayer:GetAttribute("Candy")) or 0
end

function Orchestrator:getRank()
	local rc = Utils.getShared("RebirthConfig")
	if rc and rc.Of then
		local ok, val = pcall(rc.Of, LocalPlayer)
		if ok and type(val) == "number" then
			return val
		end
	end
	return tonumber(LocalPlayer:GetAttribute("Rebirths")) or 0
end

function Orchestrator:getNextRankReq()
	local rc = Utils.getShared("RebirthConfig")
	if rc and rc.Next then
		local ok, req = pcall(rc.Next, self:getRank())
		if ok and type(req) == "number" then
			return req
		end
	end
	return nil
end

function Orchestrator:getShipLevel()
	return tonumber(LocalPlayer:GetAttribute("ShipLevel")) or 1
end

function Orchestrator:getReactorLevel()
	local rc = Utils.getShared("RollConfig")
	if rc and rc.Level then
		local ok, val = pcall(rc.Level, LocalPlayer)
		if ok and type(val) == "number" then
			return val
		end
	end
	return tonumber(LocalPlayer:GetAttribute("RollLevel")) or 1
end

function Orchestrator:getCurrentPlanetId()
	local ship = Utils.getMyShip()
	if ship then
		local pid = ship:GetAttribute("Planet")
		if type(pid) == "string" and pid ~= "" then
			return pid
		end
	end
	return nil
end

-- Exact MasteryConfig inspection for currently equipped weapon (with zero-require fallback via WeaponCatalog!)
function Orchestrator:getEquippedMasteryInfo()
	local weaponId = LocalPlayer:GetAttribute("Weapon")
	if type(weaponId) ~= "string" or weaponId == "" then
		weaponId = "Fist"
	end
	local mc = Utils.getShared("MasteryConfig")
	local wm = Utils.getShared("WeaponMenu")
	if mc and type(mc.Has) == "function" then
		local okHas, hasMastery = pcall(mc.Has, weaponId)
		if not okHas or not hasMastery then
			return weaponId, false, 10, 10, true
		end
		local lv = 1
		if wm and wm.LevelOf then
			local okL, valL = pcall(wm.LevelOf, LocalPlayer, weaponId)
			if okL and type(valL) == "number" then
				lv = valL
			end
		else
			lv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_" .. weaponId)) or 1
		end
		local attrName = (mc.Attribute and mc.Attribute(weaponId)) or ("Mastery_" .. weaponId)
		local pts = tonumber(LocalPlayer:GetAttribute(attrName)) or 0
		local cap = tonumber(mc.Cap) or 10
		local curM = cap
		if mc.Progress then
			local okP, m = pcall(mc.Progress, weaponId, lv, pts)
			if okP and type(m) == "number" then
				curM = m
			end
		end
		local isMaxed = curM >= cap
		if mc.Maxed then
			local okMax, resMax = pcall(mc.Maxed, weaponId, lv, pts)
			if okMax and type(resMax) == "boolean" then
				isMaxed = resMax
			end
		end
		return weaponId, true, curM, cap, isMaxed
	end

	-- Zero-require built-in fallback using WeaponCatalog + Mastery_<id> attribute
	local catEntry = WeaponCatalog.ById[weaponId]
	local rarity = catEntry and catEntry.Rarity or "Common"
	local hasM = (weaponId == "Fist") or ((WeaponCatalog.RARITY_ORDER[rarity] or 0) >= 1)
	if not hasM then
		return weaponId, false, 10, 10, true
	end
	local pts = tonumber(LocalPlayer:GetAttribute("Mastery_" .. weaponId)) or 0
	local goals = WeaponCatalog.MASTERY_GOALS[rarity] or WeaponCatalog.MASTERY_GOALS.Legendary
	local startM = WeaponCatalog.MASTERY_START[rarity] or 1
	local curM = startM
	local rem = pts
	while curM < 10 do
		local g = goals[math.clamp(curM - startM + 1, 1, #goals)] or 60
		if rem < g then
			break
		end
		rem = rem - g
		curM = curM + 1
	end
	return weaponId, true, curM, 10, curM >= 10
end

local PUSH_REC_RATIO = 0.60

-- Exact 60% push threshold (user-tuned): push next planet once Power >= 60% of Recommended, then loop new planet for its Bag!
function Orchestrator:getWeaponRecFactor()
	local wId = LocalPlayer:GetAttribute("Weapon")
	if type(wId) ~= "string" or wId == "" then
		wId = "Fist"
	end
	local entry = WeaponCatalog.ById[wId]
	local rarity = (entry and entry.Rarity) or "Common"
	return PUSH_REC_RATIO, wId, rarity
end

function Orchestrator:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	if not pc or type(pc.Planets) ~= "table" then
		return 0, 76, nil, nil, nil, 1
	end
	local cleared = 0
	local total = #pc.Planets
	local highestUnlocked = nil
	local highestUnlockedIdx = 1
	local nextUnobliterated = nil
	local bestByPower = nil
	local power = self:getPower()
	local recFactor = self:getWeaponRecFactor()
	local recMap = type(pc.Recommended) == "table" and pc.Recommended or nil

	for idx, def in ipairs(pc.Planets) do
		local isUnlocked = true
		if pc.Unlocked then
			local okU, resU = pcall(pc.Unlocked, LocalPlayer, def)
			isUnlocked = okU and (resU == true)
		end
		local obVal = LocalPlayer:GetAttribute("Obliterated_" .. tostring(def.Id))
		local isOblit = (type(obVal) == "number" and obVal >= 1) or (obVal == true)
		if isOblit then
			cleared = cleared + 1
		end
		if isUnlocked then
			highestUnlocked = def
			highestUnlockedIdx = idx
			if not isOblit and not nextUnobliterated then
				nextUnobliterated = def
			end
			local recPwr = recMap and tonumber(recMap[def.Id]) or 0
			if power >= (recPwr * recFactor) then
				bestByPower = def
			end
		end
	end
	return cleared, total, highestUnlocked, nextUnobliterated, bestByPower, highestUnlockedIdx
end

-- Step-Down Rotation Ring: starts `stepsBack` (default 2) below highest unlocked planet and descends for `count` (default 6) planets
-- Example: at Planet #10 -> ring is Planets {8, 7, 6, 5, 4, 3} so Planet #8 regrows (~10s) by the time #3 is destroyed!
function Orchestrator:getStepDownRing(stepsBack, count)
	local pc = Utils.getShared("PlanetConfig")
	if not pc or type(pc.Planets) ~= "table" or #pc.Planets == 0 then
		return {}
	end
	local back = tonumber(stepsBack) or 2
	local size = tonumber(count) or 6
	local _, _, _, _, _, highestIdx = self:getPlanetProgress()

	local startIdx = math.max(1, highestIdx - back)
	local ring = {}
	for offset = 0, size - 1 do
		local idx = startIdx - offset
		if idx >= 1 and pc.Planets[idx] then
			table.insert(ring, pc.Planets[idx])
		end
	end
	if #ring == 0 and pc.Planets[1] then
		table.insert(ring, pc.Planets[1])
	end
	return ring
end

-- Goal-Driven Decision Engine: cleanly decides Train vs Combat (Mastery / PushPlanet / OreForBag / Train)
function Orchestrator:decideGoal()
	local combatMod = self.modules["combat"]
	local trainMod = self.modules["train"]
	local combatOn = combatMod and combatMod:isEnabled()
	local trainOn = trainMod and trainMod:isEnabled()

	if combatOn and not trainOn then
		local _, hasM, curM, capM, isMaxed = self:getEquippedMasteryInfo()
		if combatMod.config.AUTO_MASTERY_FARM and hasM and not isMaxed then
			self.currentGoalLabel = string.format("Mastery %d/%d (ถอย 2 ขั้น)", curM, capM)
			return "Mastery", nil
		end
		self.currentGoalLabel = "ตีดาว (" .. tostring(combatMod.config.TRAVEL_MODE) .. ")"
		return "Combat", nil
	end

	if trainOn and not combatOn then
		self.currentGoalLabel = "ซ้อมหมัด (Train Only)"
		return "Train", nil
	end

	if not combatOn and not trainOn then
		self.currentGoalLabel = "Idle"
		return "Idle", nil
	end

	-- BOTH Train & Combat are ON: intelligent goal arbitration!
	-- Priority 1: Max out equipped weapon Mastery to 10/10 using Step-Down Ring
	local wId, hasM, curM, capM, isMaxed = self:getEquippedMasteryInfo()
	if combatMod.config.AUTO_MASTERY_FARM and hasM and not isMaxed then
		self.currentGoalLabel = string.format("ฟาร์ม Mastery %s (%d/%d)", wId, curM, capM)
		return "Mastery", nil
	end

	local _, _, highestUnlocked, nextUnoblit, bestByPower = self:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	local recMap = (pc and type(pc.Recommended) == "table") and pc.Recommended or nil
	local power = self:getPower()
	local recFactor = self:getWeaponRecFactor()

	local tc = Utils.getShared("TrainConfig")
	local bars = tc and tc.Bars
	local curTier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local curBar = (type(bars) == "table") and bars[math.clamp(curTier, 1, #bars)] or nil
	local nextBar = (type(bars) == "table") and bars[curTier + 1] or nil
	local ore = self:getOre()
	local canBuyNextBag = (nextBar ~= nil and type(nextBar.Cost) == "number" and ore >= nextBar.Cost and trainMod.config.AUTO_UPGRADE_BAG ~= false)

	-- Priority 2: Push next un-obliterated planet using weapon-scaled Recommended Power (or finish mid-kill >= 35% of effRec!)
	-- Bag-Ready Escape: if Ore already covers the next x2 Bag and planet still has > 15% HP, return to buy the Bag immediately!
	local function isPlanetRegrowing(pid)
		local planets = workspace:FindFirstChild("Planets")
		local pObj = planets and planets:FindFirstChild(pid)
		if not pObj then
			return false
		end
		if pObj:GetAttribute("Obliterated") == true then
			return true
		end
		local regrowAt = tonumber(pObj:GetAttribute("RegrowAt")) or 0
		return regrowAt > workspace:GetServerTimeNow()
	end

	if nextUnoblit then
		local rawRec = recMap and tonumber(recMap[nextUnoblit.Id]) or 0
		local effRec = rawRec * recFactor
		local planets = workspace:FindFirstChild("Planets")
		local pObj = planets and planets:FindFirstChild(nextUnoblit.Id)
		local midKill = false
		local hpFrac = 1
		if pObj and pObj:GetAttribute("Obliterated") ~= true then
			local hp = tonumber(pObj:GetAttribute("Health")) or 1
			local hpMax = tonumber(pObj:GetAttribute("HealthMax")) or 1
			if hpMax > 0 then
				hpFrac = hp / hpMax
				if power >= effRec * 0.35 and hpFrac < 0.96 then
					midKill = true
				end
			end
		end
		if canBuyNextBag and hpFrac > 0.15 then
			self.currentGoalLabel = string.format("Ore ครบ Bag #%d! กลับซื้อกระสอบ ×2 (HP %.0f%%)", curTier + 1, hpFrac * 100)
			return "Train", nil
		end
		if power >= effRec or midKill then
			if isPlanetRegrowing(nextUnoblit.Id) then
				self.currentGoalLabel = "รอดาว " .. tostring(nextUnoblit.Name or nextUnoblit.Id) .. " เกิด → ซ้อมหมัดรอ!"
				return "Train", nil
			end
			self.currentGoalLabel = string.format("ตีปลดดาว %s (ถึง 60%%: %s)", tostring(nextUnoblit.Name or nextUnoblit.Id), Utils.fmtNum(effRec))
			return "PushPlanet", nextUnoblit
		end
	end

	-- Priority 3: Strategy-Driven Bag Ore / Planet Farming Engine
	local strategy = self.farmStrategy or "Smart"
	local nextRankReq = self:getNextRankReq()
	local rawTargetRec = (nextUnoblit and recMap) and tonumber(recMap[nextUnoblit.Id]) or nil
	local targetRec = rawTargetRec and (rawTargetRec * recFactor) or nil

	-- Update live exponential-smoothed Power/s & Ore/s rates (guarded against resets & idle)
	self:sampleRates()

	-- Priority 3: Strategy-Driven Bag Ore / Planet Farming Engine
	if strategy == "PlanetFirst" and bestByPower then
		if isPlanetRegrowing(bestByPower.Id) then
			self.currentGoalLabel = "รอดาว " .. tostring(bestByPower.Name or bestByPower.Id) .. " เกิด → ซ้อมหมัดรอ!"
			return "Train", nil
		end
		self.currentGoalLabel = "Planet First: ฟาร์ม " .. tostring(bestByPower.Name or bestByPower.Id) .. " (Ore/Shards/Quests)"
		return "OreForBag", bestByPower
	end

	if combatMod.config.AUTO_BAG_ORE and nextBar and type(nextBar.Cost) == "number" and ore < nextBar.Cost and bestByPower then
		local recFarm = (recMap and tonumber(recMap[bestByPower.Id]) or 0) * recFactor
		if power >= recFarm then
			local shouldFarmBag = false
			local reasonLabel = nil
			local pctBag = (ore / math.max(1, nextBar.Cost)) * 100

			if strategy == "TrainFirst" then
				if ore >= (nextBar.Cost * 0.80) then
					shouldFarmBag = true
					reasonLabel = string.format("ปิดยอด Bag #%d (%.0f%%)", curTier + 1, pctBag)
				end
			else
				-- Reset Ore/s probe whenever a brand-new planet becomes bestByPower so we immediately farm & evaluate its new Bag!
				if bestByPower.Id ~= self._lastFarmedPlanetId then
					self._lastFarmedPlanetId = bestByPower.Id
					self.oreSampleSeconds = 0
					self.oreRate = 0
				end

				-- SMART STRATEGY: Pair-Bag Detection (<= 5x jump) + New-Planet Bag Probe + Break-Even Time Math
				local curCost = (curBar and type(curBar.Cost) == "number" and curBar.Cost > 0) and curBar.Cost or 1
				local costRatio = nextBar.Cost / curCost

				if costRatio <= 5 then
					-- Cheap 2nd bag of the SAME planet pair (~2.3x cost for ~2.0x Power/sec!)
					shouldFarmBag = true
					reasonLabel = string.format("Pair-Bag #%d (×%.1f · %.0f%%)", curTier + 1, costRatio, pctBag)
				elseif ore >= (nextBar.Cost * 0.65) then
					-- Almost done anyway — finish cleanly!
					shouldFarmBag = true
					reasonLabel = string.format("ปิดยอด Bag #%d (%.0f%%)", curTier + 1, pctBag)
				elseif self.oreSampleSeconds < 12 then
					-- Always probe the newly unlocked planet for 12s to measure true Ore/s for its new Bag!
					shouldFarmBag = true
					reasonLabel = string.format("ฟาร์มดาวใหม่ → Bag #%d (%.0f%%)", curTier + 1, pctBag)
				else
					-- Expensive tier-wall bag (~23x–41x jump): compare Time-to-Farm vs Time-Saved!
					local curPps = (curBar and curBar.PowerPerRep and curBar.RepTime and curBar.RepTime > 0)
						and (curBar.PowerPerRep / curBar.RepTime) or 1
					local nextPps = (nextBar.PowerPerRep and nextBar.RepTime and nextBar.RepTime > 0)
						and (nextBar.PowerPerRep / nextBar.RepTime) or (curPps * 2)
					local bagMult = math.max(1.15, nextPps / math.max(1e-9, curPps))
					local savingsRatio = 1 - (1 / bagMult) -- ~0.50 for 2x bag

					local goalPwr = nil
					if nextRankReq and targetRec then
						goalPwr = math.min(nextRankReq, targetRec)
					else
						goalPwr = nextRankReq or targetRec
					end

					if self.oreRate > 0 and self.powerRate > 0 and goalPwr and goalPwr > power then
						local tFarm = (nextBar.Cost - ore) / self.oreRate
						local tTrain = (goalPwr - power) / self.powerRate
						if tFarm < (tTrain * savingsRatio) and tFarm <= 600 then
							shouldFarmBag = true
							reasonLabel = string.format("Break-Even Bag #%d (ฟาร์ม %s < คุ้ม %s)", curTier + 1, Utils.fmtTime(tFarm), Utils.fmtTime(tTrain * savingsRatio))
						end
					end
				end
			end

			if shouldFarmBag then
				if isPlanetRegrowing(bestByPower.Id) then
					self.currentGoalLabel = "รอดาว " .. tostring(bestByPower.Name or bestByPower.Id) .. " เกิด → ซ้อมหมัดรอ!"
					return "Train", nil
				end
				self.currentGoalLabel = string.format("ตี %s → %s", tostring(bestByPower.Name or bestByPower.Id), reasonLabel)
				return "OreForBag", bestByPower
			end
		end
	end

	-- Priority 4: Train continuously on PunchBag until Rank Up OR Power hits next planet's Recommended Power!
	if nextRankReq and targetRec then
		local goalPwr = math.min(nextRankReq, targetRec)
		local goalName = (nextRankReq <= targetRec) and "Rank Up" or tostring(nextUnoblit.Name or nextUnoblit.Id)
		self.currentGoalLabel = string.format("ซ้อมหมัด → %s (%s/%s)", goalName, Utils.fmtNum(power), Utils.fmtNum(goalPwr))
	elseif nextRankReq then
		self.currentGoalLabel = string.format("ซ้อมหมัด → Rank Up (%s/%s)", Utils.fmtNum(power), Utils.fmtNum(nextRankReq))
	elseif highestUnlocked then
		self.currentGoalLabel = "ตีดาวสูงสุด (" .. tostring(highestUnlocked.Name or highestUnlocked.Id) .. ")"
		return "Combat", highestUnlocked
	end
	return "Train", nil
end

-- Exponentially-smoothed live rate tracker (ignores Rank-Up / Bag-Buy drops & idle periods)
function Orchestrator:sampleRates()
	local now = os.clock()
	local power = self:getPower()
	local ore = self:getOre()

	if self._lastSampleAt <= 0 then
		self._lastSampleAt = now
		self._lastPower = power
		self._lastOre = ore
		return
	end

	local dt = now - self._lastSampleAt
	if dt < 1.5 then
		return
	end

	local dPower = power - self._lastPower
	local dOre = ore - self._lastOre

	if dPower > 0 and self.activeOwner == "Train" then
		local inst = dPower / dt
		self.powerRate = (self.powerRate > 0) and (self.powerRate * 0.72 + inst * 0.28) or inst
	elseif dPower < 0 then
		-- Rank Up reset Power: ignore sample delta
		self._lastPower = power
	end

	if dOre > 0 then
		local inst = dOre / dt
		self.oreRate = (self.oreRate > 0) and (self.oreRate * 0.65 + inst * 0.35) or inst
		self.oreSampleSeconds = self.oreSampleSeconds + math.min(dt, 6)
	elseif dOre < 0 then
		-- Bag / upgrade purchase spent Ore: ignore sample delta
		self._lastOre = ore
	elseif self.activeOwner == "Combat" or self.activeOwner == "CandyCrash" or self.activeOwner == "Raid" then
		-- Count active combat time toward probe window even between chunk drops
		self.oreSampleSeconds = self.oreSampleSeconds + math.min(dt, 6)
	end

	self._lastSampleAt = now
	self._lastPower = power
	self._lastOre = ore
end

-- Always-fresh Goal & Milestone Snapshot for UI (never stuck on "Idle"!)
function Orchestrator:getGoalSnapshot()
	local power = self:getPower()
	local ore = self:getOre()
	local rank = self:getRank()
	local nextRankReq = self:getNextRankReq()
	local _, _, highestUnlocked, nextUnoblit = self:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	local recMap = (pc and type(pc.Recommended) == "table") and pc.Recommended or nil
	local recFactor = self:getWeaponRecFactor()
	local rawTargetRec = (nextUnoblit and recMap) and tonumber(recMap[nextUnoblit.Id]) or nil
	local targetRec = rawTargetRec and (rawTargetRec * recFactor) or nil
	local wId, hasM, curM, capM, isMaxed = self:getEquippedMasteryInfo()

	local tc = Utils.getShared("TrainConfig")
	local bars = tc and tc.Bars
	local curTier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local nextBar = (type(bars) == "table") and bars[curTier + 1] or nil

	-- Determine active live goal label + percentage
	local activeLabel = self.currentGoalLabel
	local pct = 0

	if self.activeOwner == "Infinite" then
		activeLabel = "♾️ Infinite Mode (Solo) กำลังลุยเวฟ"
		pct = 100
	elseif self.activeOwner == "TreeEvent" then
		activeLabel = "🎄 Tree Event (:22) เก็บไฟ + ตี Krampus (+1K Snow)"
		pct = 100
	elseif self.activeOwner == "Raid" then
		activeLabel = "🔥 Raid Boss (:00) กำลังตีบอส"
		pct = 100
	elseif self.activeOwner == "CandyCrash" then
		activeLabel = "❄️ Snow Blast (:15) ฟาร์มดาวง่าย M1 ล้วน"
		pct = 100
	elseif self.activeOwner == "RollCollect" then
		activeLabel = "🎲 กำลังเก็บผลสุ่ม Core Reactor"
		pct = 100
	else
		-- Compute live decision so Goal is ALWAYS up-to-date even when AutoCombat is off or paused
		local goalKind = self:decideGoal()
		activeLabel = self.currentGoalLabel

		if goalKind == "Mastery" and hasM and capM > 0 then
			pct = math.clamp((curM / capM) * 100, 0, 100)
		elseif goalKind == "PushPlanet" then
			pct = 100
		elseif goalKind == "OreForBag" and nextBar and type(nextBar.Cost) == "number" and nextBar.Cost > 0 then
			pct = math.clamp((ore / nextBar.Cost) * 100, 0, 100)
		else
			-- Training or Idle: show progress toward the closest Power milestone (Rank Up vs Next Planet)
			local goalPwr = nil
			local goalName = nil
			if nextRankReq and targetRec then
				if nextRankReq <= targetRec then
					goalPwr = nextRankReq
					goalName = "Rank " .. tostring(rank + 1)
				else
					goalPwr = targetRec
					goalName = tostring(nextUnoblit.Name or nextUnoblit.Id)
				end
			elseif nextRankReq then
				goalPwr = nextRankReq
				goalName = "Rank " .. tostring(rank + 1)
			elseif targetRec and nextUnoblit then
				goalPwr = targetRec
				goalName = tostring(nextUnoblit.Name or nextUnoblit.Id)
			end

			if goalPwr and goalPwr > 0 then
				pct = math.clamp((power / goalPwr) * 100, 0, 100)
				if goalKind == "Idle" or activeLabel == "Idle" or activeLabel == "ซ้อมหมัด (Train Only)" then
					local prefix = (goalKind == "Idle") and "เป้าหมายถัดไป → " or "ซ้อมหมัด → "
					activeLabel = string.format("%s%s (%s / %s · %.0f%%)", prefix, goalName, Utils.fmtNum(power), Utils.fmtNum(goalPwr), pct)
				end
			elseif highestUnlocked and (goalKind == "Idle" or activeLabel == "Idle") then
				activeLabel = "ฟาร์มดาวสูงสุด (" .. tostring(highestUnlocked.Name or highestUnlocked.Id) .. ")"
				pct = 100
			end
		end
	end

	-- Build crisp milestone breakdown lines
	local rankLine = nextRankReq
		and string.format("Rank %d: %s / %s (%.0f%%)", rank + 1, Utils.fmtNum(power), Utils.fmtNum(nextRankReq), math.clamp((power / math.max(1, nextRankReq)) * 100, 0, 100))
		or string.format("Rank %d (MAX)", rank)

	local planetLine = "ปลดครบทุกดาวแล้ว!"
	if nextUnoblit then
		local pName = tostring(nextUnoblit.Name or nextUnoblit.Id)
		if targetRec and targetRec > 0 then
			planetLine = string.format("ดาว %s: Power %s / %s (%.0f%%)", pName, Utils.fmtNum(power), Utils.fmtNum(targetRec), math.clamp((power / targetRec) * 100, 0, 100))
		else
			planetLine = "ดาวถัดไป: " .. pName
		end
	end

	local bagLine = string.format("Bag #%d (MAX)", curTier)
	if nextBar and type(nextBar.Cost) == "number" and nextBar.Cost > 0 then
		bagLine = string.format("Bag #%d: Ore %s / %s (%.0f%%)", curTier + 1, Utils.fmtNum(ore), Utils.fmtNum(nextBar.Cost), math.clamp((ore / nextBar.Cost) * 100, 0, 100))
	end

	local masteryLine = hasM
		and string.format("Mastery %s: %d/%d%s", wId, curM, capM, isMaxed and " (MAX)" or "")
		or ("อาวุธ: " .. tostring(wId))

	local rateParts = {}
	if self.powerRate > 0 then
		table.insert(rateParts, "Pwr/s: " .. Utils.fmtNum(self.powerRate))
	end
	if self.oreRate > 0 then
		table.insert(rateParts, "Ore/s: " .. Utils.fmtNum(self.oreRate))
	end
	local rateLine = (#rateParts > 0)
		and ("Strategy: " .. tostring(self.farmStrategy or "Smart") .. "  |  " .. table.concat(rateParts, " · "))
		or ("Strategy: " .. tostring(self.farmStrategy or "Smart") .. "  |  กำลังวัดความเร็วฟาร์มสด...")

	return {
		activeLabel = tostring(activeLabel or "Idle"),
		pct = pct,
		detailText = string.format("• %s\n• %s\n• %s  |  %s\n• %s", rankLine, planetLine, bagLine, masteryLine, rateLine),
	}
end

function Orchestrator:getRaidState()
	if not self.raidState or not self.raidState.Parent then
		self.raidState = ReplicatedStorage:FindFirstChild("RaidState")
	end
	return self.raidState
end

function Orchestrator:isRaidActive()
	local rs = self:getRaidState()
	return rs ~= nil and rs:GetAttribute("State") == "Active"
end

function Orchestrator:getRaidCountdown()
	local now = workspace:GetServerTimeNow()
	local rs = self:getRaidState()
	if rs and rs:GetAttribute("State") == "Active" then
		local ends = tonumber(rs:GetAttribute("Ends")) or (now + 60)
		return true, math.max(0, ends - now)
	end
	local rc = Utils.getShared("RaidConfig")
	if rc and rc.NextStart then
		local ok, nextAt = pcall(rc.NextStart, now)
		if ok and type(nextAt) == "number" then
			return false, math.max(0, nextAt - now)
		end
	end
	return false, 1800 - (now % 1800)
end

function Orchestrator:getTreeCountdown()
	local now = workspace:GetServerTimeNow()
	local treeFolder = ReplicatedStorage:FindFirstChild("TreeTest")
	local st = treeFolder and treeFolder:FindFirstChild("State")
	local phase = st and st:GetAttribute("Phase")
	if phase == "Intro" or phase == "Play" then
		local endsAt = tonumber(st:GetAttribute("Ends"))
		if endsAt and endsAt > now then
			return true, endsAt - now
		end
		return true, 60
	end
	local every = 1800
	local offset = 1320 -- :22 & :52
	local length = 300  -- 5 minutes
	local startAt = math.floor((now - offset) / every) * every + offset
	if now >= startAt and now < (startAt + length) then
		return true, (startAt + length) - now
	end
	if now >= (startAt + length) then
		startAt = startAt + every
	end
	return false, math.max(0, startAt - now)
end

function Orchestrator:isTreeActive()
	local treeFolder = ReplicatedStorage:FindFirstChild("TreeTest")
	local st = treeFolder and treeFolder:FindFirstChild("State")
	local phase = st and st:GetAttribute("Phase")
	if phase == "Intro" or phase == "Play" then
		return true
	end
	return false
end

function Orchestrator:isCandyActive()
	local sc = Utils.getShared("SugarRushConfig")
	if sc and sc.On then
		local ok, on = pcall(sc.On)
		if ok then
			return on == true
		end
	end
	return workspace:GetAttribute("SugarRush") == true
end

function Orchestrator:getCandyCountdown()
	local now = workspace:GetServerTimeNow()
	local sc = Utils.getShared("SugarRushConfig")
	if self:isCandyActive() then
		local endsAttr = (sc and sc.EndsAttribute) or "SugarRushEnds"
		local ends = tonumber(workspace:GetAttribute(endsAttr))
		if ends then
			return true, math.max(0, ends - now)
		end
	end
	local nextAttr = (sc and sc.NextAttribute) or "SugarRushNext"
	local nextTs = tonumber(workspace:GetAttribute(nextAttr))
	if nextTs and nextTs > now then
		return false, nextTs - now
	end
	if sc and sc.Window then
		local ok, startAt, endAt = pcall(sc.Window, now)
		if ok and type(startAt) == "number" and type(endAt) == "number" then
			if now >= startAt and now < endAt then
				return true, endAt - now
			end
			return false, math.max(0, startAt - now)
		end
	end
	local offset = 900
	return false, 1800 - ((now - offset) % 1800)
end

function Orchestrator:equipStoneFor(context)
	local equipAction = Utils.getRemote("EquipAction")
	if not self.dynamicStoneSwap or not equipAction then
		return
	end
	local now = os.clock()
	if (now - self.lastStoneSwapAt) < 1.5 then
		return
	end
	local owned = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Stones"))
	local desired = nil
	if context == "Raid" then
		desired = owned["Echo"] and "Echo" or (owned["Power"] and "Power" or (owned["Blaze"] and "Blaze" or nil))
	elseif context == "Train" then
		desired = owned["Power"] and "Power" or (owned["Echo"] and "Echo" or nil)
	elseif context == "Combat" then
		desired = owned["Blaze"] and "Blaze" or (owned["Power"] and "Power" or nil)
	end
	if not desired then
		return
	end
	if LocalPlayer:GetAttribute("Stone") ~= desired then
		self.lastStoneSwapAt = now
		pcall(function()
			equipAction:FireServer("Stone", desired)
		end)
	end
end

function Orchestrator:applyPreset(preset)
	self.activePreset = preset
	local mTrain = self.modules["train"]
	local mCombat = self.modules["combat"]
	local mEconomy = self.modules["economy"]
	local mEvents = self.modules["events"]
	local mRoll = self.modules["roll"]
	local mRank = self.modules["rank"]
	local mSkip = self.modules["skip"]

	if mSkip then
		mSkip.config.ENABLED = true
		mSkip.config.SKIP_CUTSCENES = true
		mSkip.config.SKIP_POPUPS = true
		mSkip.config.FAST_MODE = true
		mSkip:applyFastSettings()
	end

	if preset == "Early" then
		self.dynamicStoneSwap = true
		if mTrain then
			mTrain.config.ENABLED = true
			mTrain.config.AUTO_CLAIM_BOOST = true
			mTrain.config.AUTO_UPGRADE_BAG = true
		end
		if mRank then
			mRank.config.ENABLED = true
		end
		if mCombat then
			mCombat.config.ENABLED = true
			mCombat.config.AUTO_TRAVEL = true
			mCombat.config.TRAVEL_MODE = "Push"
			mCombat.config.AUTO_SKILLS = true
			mCombat.config.AUTO_MASTERY_FARM = true
			mCombat.config.AUTO_BAG_ORE = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = false
			mCombat.config.SMART_GOAL = true
		end
		if mEconomy then
			mEconomy.config.ENABLED = true
			mEconomy.config.AUTO_QUESTS = true
			mEconomy.config.AUTO_ACHIEVEMENTS = true
			mEconomy.config.AUTO_REWARDS = true
			mEconomy.config.AUTO_UPGRADE_TREE = true
			mEconomy.config.AUTO_SHIP_UPGRADE = true
		end
		if mEvents then
			mEvents.config.AUTO_RAID = true
			mEvents.config.AUTO_RAID_CHEST = true
			mEvents.config.AUTO_CANDY = true
			mEvents.config.AUTO_TREE = true
		end
		if mRoll then
			mRoll.config.ENABLED = true
			mRoll.config.AUTO_TRAIT_ROLL = false
		end
	elseif preset == "Mid" then
		self.dynamicStoneSwap = true
		if mTrain then
			mTrain.config.ENABLED = true
			mTrain.config.AUTO_CLAIM_BOOST = true
			mTrain.config.AUTO_UPGRADE_BAG = true
		end
		if mRank then
			mRank.config.ENABLED = true
		end
		if mCombat then
			mCombat.config.ENABLED = true
			mCombat.config.AUTO_TRAVEL = true
			mCombat.config.TRAVEL_MODE = "Push"
			mCombat.config.AUTO_SKILLS = true
			mCombat.config.AUTO_MASTERY_FARM = true
			mCombat.config.AUTO_BAG_ORE = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
			mCombat.config.SMART_GOAL = true
		end
		if mEconomy then
			mEconomy.config.ENABLED = true
			mEconomy.config.AUTO_QUESTS = true
			mEconomy.config.AUTO_ACHIEVEMENTS = true
			mEconomy.config.AUTO_REWARDS = true
			mEconomy.config.AUTO_UPGRADE_TREE = true
			mEconomy.config.AUTO_SHIP_UPGRADE = true
		end
		if mEvents then
			mEvents.config.AUTO_RAID = true
			mEvents.config.AUTO_RAID_CHEST = true
			mEvents.config.AUTO_CANDY = true
			mEvents.config.AUTO_TREE = true
		end
		if mRoll then
			mRoll.config.ENABLED = true
			mRoll.config.AUTO_TRAIT_ROLL = false
			mRoll.config.TRAIT_STOP_BAND = 3
		end
	elseif preset == "Endgame" then
		self.dynamicStoneSwap = true
		if mTrain then
			mTrain.config.ENABLED = true
			mTrain.config.AUTO_CLAIM_BOOST = true
			mTrain.config.AUTO_UPGRADE_BAG = true
		end
		if mRank then
			mRank.config.ENABLED = true
		end
		if mCombat then
			mCombat.config.ENABLED = true
			mCombat.config.AUTO_TRAVEL = true
			mCombat.config.TRAVEL_MODE = "Farm"
			mCombat.config.AUTO_SKILLS = true
			mCombat.config.AUTO_MASTERY_FARM = true
			mCombat.config.AUTO_BAG_ORE = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
			mCombat.config.SMART_GOAL = true
		end
		if mEconomy then
			mEconomy.config.ENABLED = true
			mEconomy.config.AUTO_QUESTS = true
			mEconomy.config.AUTO_ACHIEVEMENTS = true
			mEconomy.config.AUTO_REWARDS = true
			mEconomy.config.AUTO_UPGRADE_TREE = true
			mEconomy.config.AUTO_SHIP_UPGRADE = true
		end
		if mEvents then
			mEvents.config.AUTO_RAID = true
			mEvents.config.AUTO_RAID_CHEST = true
			mEvents.config.AUTO_CANDY = true
			mEvents.config.AUTO_TREE = true
		end
		if mRoll then
			mRoll.config.ENABLED = true
			mRoll.config.AUTO_TRAIT_ROLL = false
			mRoll.config.TRAIT_STOP_BAND = 4
		end
	end

	self:notifyChanged()
end

function Orchestrator:setAutopilot(enabled)
	self.autopilotEnabled = enabled
	if enabled then
		self:applyPreset(self.activePreset)
	else
		for name, mod in pairs(self.modules) do
			if name ~= "skip" and mod and type(mod.setEnabled) == "function" then
				mod:setEnabled(false)
			end
		end
		if self.activeOwner and SPACE_OWNERS[self.activeOwner] then
			Utils.returnToMyShip()
		end
		self.activeOwner = nil
		self.activePriority = 0
		self.currentGoalLabel = "Idle"
	end
	self:notifyChanged()
end

function Orchestrator:exportConfig()
	local data = {
		version = 3,
		preset = self.activePreset,
		farmStrategy = self.farmStrategy,
		autopilot = self.autopilotEnabled,
		antiAfk = self.antiAfkEnabled,
		dynamicStoneSwap = self.dynamicStoneSwap,
		uiTheme = self.uiTheme,
		windTheme = self.windTheme,
		modules = {},
	}
	for name, mod in pairs(self.modules) do
		if mod and type(mod.config) == "table" then
			local copy = {}
			for k, v in pairs(mod.config) do
				copy[k] = v
			end
			data.modules[name] = copy
		end
	end
	return data
end

function Orchestrator:importConfig(data)
	if type(data) ~= "table" then
		return false
	end
	if type(data.preset) == "string" then
		self.activePreset = data.preset
	end
	if data.farmStrategy == "Smart" or data.farmStrategy == "PlanetFirst" or data.farmStrategy == "TrainFirst" then
		self.farmStrategy = data.farmStrategy
	end
	if type(data.antiAfk) == "boolean" then
		self.antiAfkEnabled = data.antiAfk
	end
	if type(data.dynamicStoneSwap) == "boolean" then
		self.dynamicStoneSwap = data.dynamicStoneSwap
	end
	if type(data.uiTheme) == "string" then
		self.uiTheme = data.uiTheme
	end
	if type(data.windTheme) == "string" then
		self.windTheme = data.windTheme
	end
	if type(data.modules) == "table" then
		for name, cfg in pairs(data.modules) do
			local mod = self.modules[name]
			if mod and type(mod.config) == "table" and type(cfg) == "table" then
				for k, v in pairs(cfg) do
					if mod.config[k] ~= nil and type(v) == type(mod.config[k]) then
						mod.config[k] = v
					end
				end
			end
		end
	end
	self:notifyChanged()
	return true
end

function Orchestrator:destroy()
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	self.activeOwner = nil
	self.activePriority = 0
end

return Orchestrator
