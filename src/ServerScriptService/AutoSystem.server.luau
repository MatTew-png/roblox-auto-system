--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AutoConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("AutoConfig"))

-- สร้าง Remotes/AutoToggle อัตโนมัติถ้ายังไม่มีใน ReplicatedStorage
local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

local autoToggleObj = remotesFolder:FindFirstChild("AutoToggle")
local AutoToggle: RemoteEvent
if autoToggleObj and autoToggleObj:IsA("RemoteEvent") then
	AutoToggle = autoToggleObj
else
	local created = Instance.new("RemoteEvent")
	created.Name = "AutoToggle"
	created.Parent = remotesFolder
	AutoToggle = created
end

type Mode = "Train" | "Roll" | "RankUp"

type PlayerProfile = {
	Power: number,
	Rank: number,
	BagPowerPerRep: number,
	Reps: number,
	RollCounts: { [string]: number },
	Auto: { [Mode]: boolean },
	Threads: { [Mode]: thread? },
}

-- ตัวอย่างข้อมูลผู้เล่นใน Memory (เปลี่ยนไปเชื่อมกับ ProfileStore / DataStore ของเกมคุณได้)
local Profiles: { [Player]: PlayerProfile } = {}
local rng = Random.new()

local function getRankMultiplier(rank: number): number
	local mult = 1
	for i = 1, math.min(rank, #AutoConfig.Ranks) do
		mult *= AutoConfig.Ranks[i].Mult
	end
	return mult
end

-- === 1) ฟังก์ชัน Train ===
local function performTrain(player: Player, profile: PlayerProfile)
	profile.Reps += 1
	local isHeavy = (profile.Reps % AutoConfig.HeavyHitEvery == 0)
	local gain = profile.BagPowerPerRep * getRankMultiplier(profile.Rank)
	if isHeavy then
		gain *= AutoConfig.HeavyHitMult
	end

	profile.Power += gain
	player:SetAttribute("Power", profile.Power)
end

-- === 2) ฟังก์ชัน Roll (พร้อม Pity) ===
local function performRoll(player: Player, profile: PlayerProfile)
	local resultId: string? = nil

	for i = #AutoConfig.RollPool, 1, -1 do
		local tier = AutoConfig.RollPool[i]
		local count = (profile.RollCounts[tier.Id] or 0) + 1
		profile.RollCounts[tier.Id] = count
		if count >= tier.PityAt and not resultId then
			resultId = tier.Id
		end
	end

	if not resultId then
		local totalWeight = 0
		for _, tier in AutoConfig.RollPool do
			totalWeight += tier.Weight
		end

		local pick = rng:NextNumber(0, totalWeight)
		for _, tier in AutoConfig.RollPool do
			pick -= tier.Weight
			if pick <= 0 then
				resultId = tier.Id
				break
			end
		end
	end

	if resultId then
		profile.RollCounts[resultId] = 0
		player:SetAttribute("LastRollResult", resultId)
		-- TODO: เพิ่มไอเทม/อาวุธเข้า Inventory ของผู้เล่นตรงนี้
	end
end

-- === 3) ฟังก์ชัน Rank Up (รีเซ็ตเฉพาะ Power) ===
local function performRankUp(player: Player, profile: PlayerProfile)
	local nextRank = AutoConfig.Ranks[profile.Rank + 1]
	if not nextRank then
		return
	end

	if profile.Power >= nextRank.PowerRequired then
		profile.Rank += 1
		profile.Power = 0
		player:SetAttribute("Rank", profile.Rank)
		player:SetAttribute("Power", profile.Power)
	end
end

local MODE_HANDLERS: { [Mode]: (Player, PlayerProfile) -> () } = {
	Train = performTrain,
	Roll = performRoll,
	RankUp = performRankUp,
}

-- หยุดและฆ่าลูปเก่าของโหมดนั้น
local function stopLoop(profile: PlayerProfile, mode: Mode)
	local oldThread = profile.Threads[mode]
	if oldThread then
		pcall(task.cancel, oldThread)
		profile.Threads[mode] = nil
	end
end

-- เริ่มลูปใหม่ (ฆ่าตัวเก่าก่อนเสมอ กันลูปซ้อน)
local function startLoop(player: Player, mode: Mode, fn: (Player, PlayerProfile) -> ())
	local profile = Profiles[player]
	if not profile then
		return
	end

	stopLoop(profile, mode)

	profile.Threads[mode] = task.spawn(function()
		local interval = AutoConfig.Intervals[mode]
		while player.Parent == Players do
			local current = Profiles[player]
			if not current or not current.Auto[mode] then
				break
			end

			fn(player, current)
			task.wait(interval)
		end

		local current = Profiles[player]
		if current and current.Threads[mode] == coroutine.running() then
			current.Threads[mode] = nil
		end
	end)
end

-- รับคำสั่งเปิด/ปิดจาก Client
AutoToggle.OnServerEvent:Connect(function(player: Player, mode: unknown, enabled: unknown)
	if typeof(mode) ~= "string" or typeof(enabled) ~= "boolean" then
		return
	end

	local handler = MODE_HANDLERS[mode :: Mode]
	local profile = Profiles[player]
	if not handler or not profile then
		return
	end

	local typedMode = mode :: Mode
	if profile.Auto[typedMode] == enabled then
		return
	end

	profile.Auto[typedMode] = enabled
	player:SetAttribute("Auto_" .. typedMode, enabled)

	if enabled then
		startLoop(player, typedMode, handler)
	else
		stopLoop(profile, typedMode)
	end
end)

Players.PlayerAdded:Connect(function(player)
	Profiles[player] = {
		Power = 0,
		Rank = 0,
		BagPowerPerRep = 10,
		Reps = 0,
		RollCounts = {},
		Auto = { Train = false, Roll = false, RankUp = false },
		Threads = {},
	}
end)

Players.PlayerRemoving:Connect(function(player)
	local profile = Profiles[player]
	if profile then
		for mode in profile.Threads do
			stopLoop(profile, mode)
		end
		Profiles[player] = nil
	end
end)
