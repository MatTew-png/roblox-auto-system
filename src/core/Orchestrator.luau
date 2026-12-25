--[[
	Orchestrator v3.2 — Priority State Machine, Clean Ship/Planet Transitions, Dynamic Stone Swap & Stage Presets
	- Never switches the player's equipped weapon (user chooses weapon/skills themselves)
	- Automatically returns character cleanly to ShipSpawn when switching from Planet/Raid back to Ship tasks (Train/Roll)
	- Integrates AutoSkip across all Presets
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Utils = require(script.Parent.Utils)

local LocalPlayer = Players.LocalPlayer

local Orchestrator = {}
Orchestrator.__index = Orchestrator

Orchestrator.PRIORITY = {
	IDLE = 0,
	TRAIN = 20,
	COMBAT = 40,
	ROLL = 60,
	CANDY = 80,
	RAID = 100,
}

local SHIP_OWNERS = {
	Train = true,
	RollCollect = true,
}

local SPACE_OWNERS = {
	Combat = true,
	Raid = true,
	CandyCrash = true,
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
		-- Clean transition between Space (Combat/Raid/Candy) and Ship (Train/RollCollect)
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

function Orchestrator:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	if not pc or type(pc.Planets) ~= "table" then
		return 0, 61, nil, nil, nil
	end
	local cleared = 0
	local total = #pc.Planets
	local highestUnlocked = nil
	local nextUnobliterated = nil
	local bestByPower = nil
	local power = self:getPower()
	local recMap = type(pc.Recommended) == "table" and pc.Recommended or nil

	for _, def in ipairs(pc.Planets) do
		local isUnlocked = true
		if pc.Unlocked then
			local okU, resU = pcall(pc.Unlocked, LocalPlayer, def)
			isUnlocked = okU and (resU == true)
		end
		-- Verified from PlanetConfig.Unlocked L1662: Obliterated_<Id> is a NUMBER (kill count >= 1), not boolean true!
		local obVal = LocalPlayer:GetAttribute("Obliterated_" .. tostring(def.Id))
		local isOblit = (type(obVal) == "number" and obVal >= 1) or (obVal == true)
		if isOblit then
			cleared = cleared + 1
		end
		if isUnlocked then
			highestUnlocked = def
			if not isOblit and not nextUnobliterated then
				nextUnobliterated = def
			end
			local recPwr = recMap and tonumber(recMap[def.Id]) or 0
			if power >= recPwr then
				bestByPower = def
			end
		end
	end
	return cleared, total, highestUnlocked, nextUnobliterated, bestByPower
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
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = false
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
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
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
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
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
			mEvents.config.AUTO_CANDY = false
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
	end
	self:notifyChanged()
end

function Orchestrator:exportConfig()
	local data = {
		version = 3,
		preset = self.activePreset,
		autopilot = self.autopilotEnabled,
		antiAfk = self.antiAfkEnabled,
		dynamicStoneSwap = self.dynamicStoneSwap,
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
	if type(data.antiAfk) == "boolean" then
		self.antiAfkEnabled = data.antiAfk
	end
	if type(data.dynamicStoneSwap) == "boolean" then
		self.dynamicStoneSwap = data.dynamicStoneSwap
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
