--!strict
--[[
	Orchestrator — Priority State Machine, Shared Game Telemetry, Dynamic Stone Swapper & Stage Presets
	Prevents movement/action collisions across Raid, Candy Crash, Core Reactor Collect, Combat, and Training.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Utils = require(script.Parent.Utils)

local LocalPlayer = Players.LocalPlayer

local Orchestrator = {}
Orchestrator.__index = Orchestrator

export type PriorityMap = {
	IDLE: number,
	TRAIN: number,
	COMBAT: number,
	ROLL: number,
	CANDY: number,
	RAID: number,
}

Orchestrator.PRIORITY = {
	IDLE = 0,
	TRAIN = 20,
	COMBAT = 40,
	ROLL = 60,
	CANDY = 80,
	RAID = 100,
} :: PriorityMap

export type PresetId = "Early" | "Mid" | "Endgame"

function Orchestrator.new()
	local self = setmetatable({
		activeOwner = nil :: string?,
		activePriority = 0,
		ownerSince = 0,

		autopilotEnabled = false,
		antiAfkEnabled = true,
		dynamicStoneSwap = true,
		activePreset = "Mid" :: PresetId,

		-- Shared cached game configs
		planetConfig = Utils.getShared("PlanetConfig", 5),
		rebirthConfig = Utils.getShared("RebirthConfig", 5),
		trainConfig = Utils.getShared("TrainConfig", 5),
		rollConfig = Utils.getShared("RollConfig", 5),
		raidConfig = Utils.getShared("RaidConfig", 5),
		sugarConfig = Utils.getShared("SugarRushConfig", 5),
		equipConfig = Utils.getShared("EquipConfig", 5),
		shipConfig = Utils.getShared("ShipConfig", 5),

		raidState = ReplicatedStorage:FindFirstChild("RaidState") :: Instance?,
		equipAction = Utils.getRemote("EquipAction", 2) :: RemoteEvent?,
		trainStop = Utils.getRemote("TrainStop", 2) :: RemoteEvent?,

		lastStoneSwapAt = 0,
		modules = {} :: { [string]: any },
		onChangeCallbacks = {} :: { () -> () },
		connections = {} :: { RBXScriptConnection },
	}, Orchestrator)

	table.insert(self.connections, Utils.attachAntiAFK(function()
		return self.antiAfkEnabled
	end))

	return self
end

function Orchestrator:registerModule(name: string, mod: any)
	self.modules[name] = mod
end

function Orchestrator:onChange(cb: () -> ())
	table.insert(self.onChangeCallbacks, cb)
end

function Orchestrator:notifyChanged()
	for _, cb in ipairs(self.onChangeCallbacks) do
		pcall(cb)
	end
end

-- Priority lock: higher priority tasks preempt lower priority ones cleanly
function Orchestrator:claim(owner: string, priority: number): boolean
	if self.activeOwner == owner then
		self.activePriority = priority
		return true
	end
	if self.activeOwner == nil or priority > self.activePriority then
		-- If preempting Train, stop training bar cleanly first
		if self.activeOwner == "Train" and owner ~= "Train" then
			self:stopTrainingSafely()
		end
		self.activeOwner = owner
		self.activePriority = priority
		self.ownerSince = os.clock()
		self:notifyChanged()
		return true
	end
	return false
end

function Orchestrator:release(owner: string)
	if self.activeOwner == owner then
		self.activeOwner = nil
		self.activePriority = 0
		self:notifyChanged()
	end
end

function Orchestrator:canRun(owner: string, priority: number): boolean
	if self.activeOwner == nil or self.activeOwner == owner then
		return true
	end
	return priority > self.activePriority
end

function Orchestrator:getOwnerLabel(): string
	if not self.activeOwner then
		return "Idle"
	end
	return string.format("%s (P%d)", self.activeOwner, self.activePriority)
end

function Orchestrator:stopTrainingSafely()
	if LocalPlayer:GetAttribute("TrainingBar") ~= nil and self.trainStop then
		pcall(function()
			(self.trainStop :: RemoteEvent):FireServer()
		end)
	end
end

-- Live Player Stats & Progression Telemetry
function Orchestrator:getPower(): number
	local stats = LocalPlayer:FindFirstChild("Stats")
	local pwr = stats and stats:FindFirstChild("Power")
	return if pwr and pwr:IsA("NumberValue") then pwr.Value else 0
end

function Orchestrator:getOre(): number
	local stats = LocalPlayer:FindFirstChild("Stats")
	local ore = stats and stats:FindFirstChild("Ore")
	return if ore and ore:IsA("NumberValue") then ore.Value else 0
end

function Orchestrator:getShards(): number
	return tonumber(LocalPlayer:GetAttribute("Shards")) or 0
end

function Orchestrator:getCandy(): number
	return tonumber(LocalPlayer:GetAttribute("Candy")) or 0
end

function Orchestrator:getRank(): number
	local rc = self.rebirthConfig
	if rc and rc.Of then
		return rc.Of(LocalPlayer)
	end
	return tonumber(LocalPlayer:GetAttribute("Rebirths")) or 0
end

function Orchestrator:getShipLevel(): number
	return tonumber(LocalPlayer:GetAttribute("ShipLevel")) or 1
end

function Orchestrator:getReactorLevel(): number
	local rc = self.rollConfig
	if rc and rc.Level then
		return rc.Level(LocalPlayer)
	end
	return tonumber(LocalPlayer:GetAttribute("RollLevel")) or 1
end

function Orchestrator:getCurrentPlanetId(): string?
	local ship = Utils.getMyShip()
	if ship then
		local pid = ship:GetAttribute("Planet")
		if type(pid) == "string" and pid ~= "" then
			return pid
		end
	end
	return nil
end

function Orchestrator:getPlanetProgress(): (number, number, any?, any?)
	local pc = self.planetConfig
	if not pc or type(pc.Planets) ~= "table" then
		return 0, 61, nil, nil
	end
	local cleared = 0
	local total = #pc.Planets
	local highestUnlocked: any = nil
	local nextUnobliterated: any = nil

	for _, def in ipairs(pc.Planets) do
		local isUnlocked = if pc.Unlocked then pc.Unlocked(LocalPlayer, def) else true
		local isOblit = LocalPlayer:GetAttribute("Obliterated_" .. tostring(def.Id)) == true
		if isOblit then
			cleared += 1
		end
		if isUnlocked then
			highestUnlocked = def
			if not isOblit and not nextUnobliterated then
				nextUnobliterated = def
			end
		end
	end
	return cleared, total, highestUnlocked, nextUnobliterated
end

-- Timed Event Clocks (Raid :00, Candy Crash :15)
function Orchestrator:getRaidState(): Instance?
	if not self.raidState or not self.raidState.Parent then
		self.raidState = ReplicatedStorage:FindFirstChild("RaidState")
	end
	return self.raidState
end

function Orchestrator:isRaidActive(): boolean
	local rs = self:getRaidState()
	return rs ~= nil and rs:GetAttribute("State") == "Active"
end

function Orchestrator:getRaidCountdown(): (boolean, number)
	local now = workspace:GetServerTimeNow()
	local rs = self:getRaidState()
	if rs and rs:GetAttribute("State") == "Active" then
		local ends = tonumber(rs:GetAttribute("Ends")) or (now + 60)
		return true, math.max(0, ends - now)
	end
	if self.raidConfig and self.raidConfig.NextStart then
		local nextAt = self.raidConfig.NextStart(now)
		return false, math.max(0, nextAt - now)
	end
	local rem = 1800 - (now % 1800)
	return false, rem
end

function Orchestrator:isCandyActive(): boolean
	local sc = self.sugarConfig
	if sc and sc.On then
		return sc.On()
	end
	return workspace:GetAttribute("SugarRush") == true
end

function Orchestrator:getCandyCountdown(): (boolean, number)
	local now = workspace:GetServerTimeNow()
	local sc = self.sugarConfig
	if self:isCandyActive() then
		local endsAttr = if sc and sc.EndsAttribute then sc.EndsAttribute else "SugarRushEnds"
		local ends = tonumber(workspace:GetAttribute(endsAttr))
		if ends then
			return true, math.max(0, ends - now)
		end
	end
	local nextAttr = if sc and sc.NextAttribute then sc.NextAttribute else "SugarRushNext"
	local nextTs = tonumber(workspace:GetAttribute(nextAttr))
	if nextTs and nextTs > now then
		return false, nextTs - now
	end
	if sc and sc.Window then
		local startAt, endAt = sc.Window(now)
		if now >= startAt and now < endAt then
			return true, endAt - now
		end
		return false, math.max(0, startAt - now)
	end
	local offset = 900
	local rem = 1800 - ((now - offset) % 1800)
	return false, rem
end

-- Dynamic Stone Swapper: Heavy ("Power") for Train, Magnet ("Blaze") for Planet, Lucky ("Echo") for Raid/Chest
function Orchestrator:equipStoneFor(context: "Train" | "Combat" | "Raid")
	if not self.dynamicStoneSwap or not self.equipAction then
		return
	end
	local now = os.clock()
	if (now - self.lastStoneSwapAt) < 1.5 then
		return
	end
	local owned = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Stones"))
	local desired: string? = nil
	if context == "Raid" then
		desired = if owned["Echo"] then "Echo" elseif owned["Power"] then "Power" elseif owned["Blaze"] then "Blaze" else nil
	elseif context == "Train" then
		desired = if owned["Power"] then "Power" elseif owned["Echo"] then "Echo" else nil
	elseif context == "Combat" then
		desired = if owned["Blaze"] then "Blaze" elseif owned["Power"] then "Power" else nil
	end
	if not desired then
		return
	end
	local current = LocalPlayer:GetAttribute("Stone")
	if current ~= desired then
		self.lastStoneSwapAt = now
		pcall(function()
			(self.equipAction :: RemoteEvent):FireServer("Stone", desired)
		end)
	end
end

-- Stage Presets (Early G1-2 / Mid G3-7 / Endgame G8-12)
function Orchestrator:applyPreset(preset: PresetId)
	self.activePreset = preset
	local mTrain = self.modules["train"]
	local mCombat = self.modules["combat"]
	local mEconomy = self.modules["economy"]
	local mEvents = self.modules["events"]
	local mRoll = self.modules["roll"]
	local mRank = self.modules["rank"]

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
			mCombat.config.AUTO_FIST_HAKI = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = false
			mCombat.config.AUTO_EQUIP_BEST = true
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
			mRoll.config.AUTO_TRAIT_ROLL = false -- Save 500 trait rerolls in Early game!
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
			mCombat.config.TRAVEL_MODE = "Push" -- Push to Godfall (Reactor Lv 9)
			mCombat.config.AUTO_SKILLS = true
			mCombat.config.AUTO_FIST_HAKI = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
			mCombat.config.AUTO_EQUIP_BEST = true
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
			mCombat.config.TRAVEL_MODE = "Farm" -- Highest unlocked planet for max Ore / Mastery
			mCombat.config.AUTO_SKILLS = true
			mCombat.config.AUTO_FIST_HAKI = true
			mCombat.config.AUTO_DASH_PUNCH = true
			mCombat.config.AUTO_ARTILLERY = true
			mCombat.config.AUTO_EQUIP_BEST = false -- Keep user's Gojo/Sukuna/Mastery weapon equipped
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
			mEvents.config.AUTO_CANDY = false -- Skip Candy in endgame unless wanted
		end
		if mRoll then
			mRoll.config.ENABLED = true
			mRoll.config.AUTO_TRAIT_ROLL = false -- User toggles Sniper explicitly on target weapon
			mRoll.config.TRAIT_STOP_BAND = 4
		end
	end

	self:notifyChanged()
end

-- Master Autopilot: dynamically balances Train (until Rank Up or burst) and Combat (push planets / farm Ore)
function Orchestrator:setAutopilot(enabled: boolean)
	self.autopilotEnabled = enabled
	if enabled then
		self:applyPreset(self.activePreset)
	else
		for _, mod in pairs(self.modules) do
			if mod and type(mod.setEnabled) == "function" then
				mod:setEnabled(false)
			end
		end
		self.activeOwner = nil
		self.activePriority = 0
	end
	self:notifyChanged()
end

-- Config Serialization
function Orchestrator:exportConfig(): { [string]: any }
	local data: { [string]: any } = {
		version = 3,
		preset = self.activePreset,
		autopilot = self.autopilotEnabled,
		antiAfk = self.antiAfkEnabled,
		dynamicStoneSwap = self.dynamicStoneSwap,
		modules = {},
	}
	for name, mod in pairs(self.modules) do
		if mod and type(mod.config) == "table" then
			data.modules[name] = table.clone(mod.config)
		end
	end
	return data
end

function Orchestrator:importConfig(data: { [string]: any }): boolean
	if type(data) ~= "table" then
		return false
	end
	if type(data.preset) == "string" then
		self.activePreset = data.preset :: PresetId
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
