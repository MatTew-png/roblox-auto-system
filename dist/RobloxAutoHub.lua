--[[
	Roblox Auto Hub v2.0 — Standalone Single-File Bundle (Destroy Planets for Powers)
	Combines modular AutoTrain + AutoRoll + AutoRankUp inside a tabbed AutoHub UI
	with synchronous kill-old-instance lifecycle on re-run.
	Source modules:
		- src/modules/AutoTrain.luau
		- src/modules/AutoRoll.luau
		- src/modules/AutoRankUp.luau
		- src/ui/AutoHub.luau
		- src/init.client.luau
]]

-- =========================================================
-- KILL PREVIOUS INSTANCE (รันซ้ำเมื่อไหร่ ล้างตัวเก่าทิ้งทันทีก่อนเริ่มใหม่)
-- =========================================================
local CLEANUP_KEY = "__ROBLOX_AUTO_SYSTEM_STOP__"
local function killPreviousInstance()
	local okGenv, genv = pcall(function()
		return getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[CLEANUP_KEY]) == "function" then
		pcall(genv[CLEANUP_KEY])
		genv[CLEANUP_KEY] = nil
	end
	if type(_G[CLEANUP_KEY]) == "function" then
		pcall(_G[CLEANUP_KEY])
		_G[CLEANUP_KEY] = nil
	end
end
killPreviousInstance()

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local Shared = ReplicatedStorage:WaitForChild("Shared", 5)
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 5)

local function safeRequire(parent, name)
	if not parent then
		return nil
	end
	local mod = parent:WaitForChild(name, 5)
	if not mod then
		return nil
	end
	local ok, res = pcall(require, mod)
	return (ok and type(res) == "table") and res or nil
end

local TrainConfig = safeRequire(Shared, "TrainConfig")
local RollConfig = safeRequire(Shared, "RollConfig")
local RebirthConfig = safeRequire(Shared, "RebirthConfig")
local WeaponMenu = safeRequire(Shared, "WeaponMenu")

local TrainStart = Remotes and Remotes:WaitForChild("TrainStart", 5) or nil
local TrainStop = Remotes and Remotes:WaitForChild("TrainStop", 5) or nil
local TrainBoostOffer = Remotes and Remotes:FindFirstChild("TrainBoostOffer") or nil
local TrainBoostClaim = Remotes and Remotes:FindFirstChild("TrainBoostClaim") or nil
local BuyBar = Remotes and Remotes:FindFirstChild("BuyBar") or nil
local EquipBag = Remotes and Remotes:FindFirstChild("EquipBag") or nil
local TraitAction = Remotes and Remotes:FindFirstChild("TraitAction") or nil
local RebirthAction = Remotes and Remotes:WaitForChild("RebirthAction", 5) or nil

local GUI_NAME = "RobloxAutoHubGui"
local GUI_TOGGLE_KEY = Enum.KeyCode.F6

local running = true
local connections = {}
local threads = {}
local refreshUI = nil

local PALETTE = {
	Bg = Color3.fromRGB(16, 20, 34),
	Panel = Color3.fromRGB(22, 27, 44),
	Card = Color3.fromRGB(30, 37, 58),
	BtnAlt = Color3.fromRGB(40, 49, 76),
	Stroke = Color3.fromRGB(70, 86, 126),
	TextMain = Color3.fromRGB(244, 247, 255),
	TextSub = Color3.fromRGB(162, 176, 210),
	Accent = Color3.fromRGB(56, 189, 248),
	AccentDim = Color3.fromRGB(30, 96, 145),
	On = Color3.fromRGB(34, 158, 92),
	OnBright = Color3.fromRGB(74, 222, 128),
	Off = Color3.fromRGB(148, 46, 56),
	OffBright = Color3.fromRGB(239, 98, 110),
	Gold = Color3.fromRGB(250, 204, 21),
	Warn = Color3.fromRGB(248, 160, 120),
}

local TRAIN_CFG = {
	ENABLED = false,
	AUTO_CLAIM_BOOST = true,
	AUTO_UPGRADE_BAG = false,
	RETRY_INTERVAL = 1.5,
}

local ROLL_CFG = {
	ENABLED = false,
	AUTO_TRAIT_ROLL = false,
	COLLECT_COOLDOWN = 1.2,
	TRAIT_INTERVAL = 0.85,
}

local RANK_CFG = {
	ENABLED = false,
	CHECK_INTERVAL = 0.6,
	DEBOUNCE_SEC = 1.5,
}

local function make(className, props, parent)
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		obj[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function fmtNum(n)
	if n ~= n then
		return "0"
	end
	local absN = math.abs(n)
	local suffixes = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc", "Ud", "Dd", "Td", "Qad", "Qid", "Sxd", "Spd", "Ocd" }
	local idx = 1
	while absN >= 1000 and idx < #suffixes do
		absN /= 1000
		idx += 1
	end
	if idx == 1 then
		return tostring(math.floor(n + 0.5))
	end
	local sign = (n < 0) and "-" or ""
	if absN >= 100 then
		return string.format("%s%.0f%s", sign, absN, suffixes[idx])
	elseif absN >= 10 then
		return string.format("%s%.1f%s", sign, absN, suffixes[idx])
	end
	return string.format("%s%.2f%s", sign, absN, suffixes[idx])
end

local function getCharParts()
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

local function walkToPos(targetPos, arriveDist)
	local _, hum, hrp = getCharParts()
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
	local waypoints = (ok and path.Status == Enum.PathStatus.Success) and path:GetWaypoints() or nil
	if not waypoints or #waypoints < 2 then
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while running and (os.clock() - t0) < 6 do
			_, hum, hrp = getCharParts()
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
		if not running then
			return false
		end
		_, hum, hrp = getCharParts()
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
		while running and (os.clock() - wpT0) < 3.0 do
			_, hum, hrp = getCharParts()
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

	_, hum, hrp = getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= arriveDist + 2
	end
	return false
end

-- =========================================================
-- [MODULE 1] AutoTrain — ตีกระสอบซ้อม + เก็บ Boost + อัปเกรดกระสอบ
-- =========================================================
local AutoTrain = {
	pausedByOther = false,
	lastStartAttempt = 0,
	lastBagCheck = 0,
	statusText = "ปิดอยู่",
}

function AutoTrain.setStatus(text)
	if AutoTrain.statusText ~= text then
		AutoTrain.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoTrain.isTraining()
	return LocalPlayer:GetAttribute("TrainingBar") ~= nil
end

function AutoTrain.getOre()
	local stats = LocalPlayer:FindFirstChild("Stats")
	local ore = stats and stats:FindFirstChild("Ore")
	if ore and ore:IsA("NumberValue") then
		return ore.Value
	end
	return 0
end

function AutoTrain.getOwnedBags()
	local owned = { [1] = true }
	local attr = LocalPlayer:GetAttribute("OwnedBags")
	if typeof(attr) == "string" then
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, attr)
		if ok and type(decoded) == "table" then
			for _, v in pairs(decoded) do
				if type(v) == "number" then
					owned[v] = true
				end
			end
			return owned
		end
	end
	local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	for i = 1, tier do
		owned[i] = true
	end
	return owned
end

function AutoTrain.getBoostRemaining()
	local untilTs = LocalPlayer:GetAttribute("TrainBoostUntil")
	if typeof(untilTs) == "number" then
		return math.max(0, untilTs - workspace:GetServerTimeNow())
	end
	return 0
end

function AutoTrain.findMyPunchBag()
	local _, _, hrp = getCharParts()
	local myUid = LocalPlayer.UserId
	local ships = workspace:FindFirstChild("Ships")
	local myShip = ships and ships:FindFirstChild(tostring(myUid))

	if myShip then
		for _, bag in ipairs(CollectionService:GetTagged("PunchBag")) do
			if bag:IsA("Model") and bag:IsDescendantOf(myShip) then
				local base = bag:FindFirstChild("Base")
				if base and base:IsA("BasePart") then
					return bag, base
				end
			end
		end
	end

	local bestBag, bestBase = nil, nil
	local bestDist = math.huge
	for _, bag in ipairs(CollectionService:GetTagged("PunchBag")) do
		if bag:IsA("Model") then
			local onOtherShip = false
			if ships and bag:IsDescendantOf(ships) then
				local cur = bag
				while cur and cur.Parent ~= ships do
					cur = cur.Parent
				end
				if cur and cur:GetAttribute("OwnerUserId") ~= nil and cur:GetAttribute("OwnerUserId") ~= myUid then
					onOtherShip = true
				end
			end
			if not onOtherShip then
				local base = bag:FindFirstChild("Base")
				if base and base:IsA("BasePart") then
					local d = hrp and (base.Position - hrp.Position).Magnitude or 0
					if d < bestDist then
						bestDist = d
						bestBag = bag
						bestBase = base
					end
				end
			end
		end
	end
	return bestBag, bestBase
end

function AutoTrain.walkToBag(base)
	local _, _, hrp = getCharParts()
	if not hrp then
		return false
	end
	local targetPos = base.Position
	if TrainConfig and TrainConfig.PickStandPoint and TrainConfig.StandCFrame then
		local okStand, standCF = pcall(function()
			local pt = TrainConfig.PickStandPoint(base, hrp.Position, nil)
			return TrainConfig.StandCFrame(base, pt, hrp.Size.Y * 0.5)
		end)
		if okStand and typeof(standCF) == "CFrame" then
			targetPos = standCF.Position
		end
	end
	AutoTrain.setStatus("กำลังเดินไปกระสอบซ้อม...")
	return walkToPos(targetPos, 6)
end

function AutoTrain.tryUpgradeBag()
	if not TRAIN_CFG.AUTO_UPGRADE_BAG then
		return
	end
	local now = os.clock()
	if (now - AutoTrain.lastBagCheck) < 2.2 then
		return
	end
	AutoTrain.lastBagCheck = now

	local bars = TrainConfig and TrainConfig.Bars
	if type(bars) ~= "table" then
		return
	end
	local curTier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local owned = AutoTrain.getOwnedBags()
	local ore = AutoTrain.getOre()

	for i = #bars, curTier + 1, -1 do
		if owned[i] and EquipBag then
			local ok, res = pcall(function()
				return EquipBag:InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				AutoTrain.setStatus("สวมกระสอบ: " .. tostring(bars[i].Name))
				return
			end
		end
	end

	for i = #bars, curTier + 1, -1 do
		local bar = bars[i]
		if not owned[i] and type(bar.Cost) == "number" and ore >= bar.Cost and BuyBar then
			local ok, res = pcall(function()
				return BuyBar:InvokeServer(i)
			end)
			if ok and type(res) == "table" and res.Ok then
				AutoTrain.setStatus("ซื้อกระสอบใหม่: " .. tostring(bar.Name))
				return
			end
		end
	end
end

function AutoTrain.stopTrainingNow()
	if TrainStop then
		pcall(function()
			TrainStop:FireServer()
		end)
	end
end

function AutoTrain.stepLoop()
	if not TRAIN_CFG.ENABLED then
		task.wait(0.4)
		return
	end
	if AutoTrain.pausedByOther then
		AutoTrain.setStatus("พักชั่วคราว (กำลังเก็บ Roll)")
		task.wait(0.25)
		return
	end

	local _, hum, hrp = getCharParts()
	if not hum or not hrp then
		AutoTrain.setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	AutoTrain.tryUpgradeBag()

	if AutoTrain.isTraining() then
		local boostRem = AutoTrain.getBoostRemaining()
		if boostRem > 0 then
			AutoTrain.setStatus(string.format("กำลังซ้อมอัตโนมัติ ⚡ (Boost %.0fs)", boostRem))
		else
			AutoTrain.setStatus("กำลังซ้อมอัตโนมัติ ✓")
		end
		task.wait(0.5)
		return
	end

	local bag, base = AutoTrain.findMyPunchBag()
	if not bag or not base then
		AutoTrain.setStatus("ไม่พบกระสอบซ้อม (PunchBag) บนยาน")
		task.wait(1.2)
		return
	end

	if (hrp.Position - base.Position).Magnitude > 8 then
		local okWalk = AutoTrain.walkToBag(base)
		if not okWalk then
			task.wait(0.6)
			return
		end
	end

	local now = os.clock()
	if TrainStart and (now - AutoTrain.lastStartAttempt) >= TRAIN_CFG.RETRY_INTERVAL then
		AutoTrain.lastStartAttempt = now
		AutoTrain.setStatus("เริ่มซ้อมที่กระสอบ...")
		pcall(function()
			TrainStart:FireServer(bag)
		end)
	end
	task.wait(0.35)
end

-- =========================================================
-- [MODULE 2] AutoRoll — เก็บผลสุ่ม Core Reactor + Pity + Trait Reroll
-- =========================================================
local AutoRoll = {
	lastCollectAt = 0,
	lastTraitAt = 0,
	collectedCount = 0,
	statusText = "ปิดอยู่",
}

function AutoRoll.setStatus(text)
	if AutoRoll.statusText ~= text then
		AutoRoll.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoRoll.findMyCollectPrompt()
	local ships = workspace:FindFirstChild("Ships")
	local myShip = ships and ships:FindFirstChild(tostring(LocalPlayer.UserId))
	if not myShip then
		return nil, nil
	end
	for _, desc in ipairs(myShip:GetDescendants()) do
		if desc:IsA("ProximityPrompt") and desc.Name == "CollectPrompt" then
			local parent = desc.Parent
			local pos = nil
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

function AutoRoll.triggerPrompt(prompt)
	local okFire = pcall(function()
		if type(fireproximityprompt) == "function" then
			fireproximityprompt(prompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire then
		local key = (prompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and prompt.KeyboardKeyCode or Enum.KeyCode.E
		local hold = math.max(0.14, (prompt.HoldDuration or 0) + 0.20)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(hold)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
end

function AutoRoll.collectNow()
	local prompt, pos = AutoRoll.findMyCollectPrompt()
	if not prompt or not pos then
		AutoRoll.setStatus("ไม่พบเครื่อง Roll บนยาน")
		return false
	end
	local _, _, hrp = getCharParts()
	if not hrp then
		return false
	end

	local maxDist = math.max(6, (prompt.MaxActivationDistance or 10) - 1.5)
	local needWalk = (hrp.Position - pos).Magnitude > maxDist
	if needWalk then
		AutoTrain.pausedByOther = true
		if AutoTrain.isTraining() then
			AutoTrain.stopTrainingNow()
			task.wait(0.15)
		end
		AutoRoll.setStatus("เดินไปเก็บผลสุ่มที่เครื่อง Roll...")
		walkToPos(pos, maxDist)
	end

	AutoRoll.setStatus("กำลังเก็บอาวุธจากเครื่อง Roll...")
	AutoRoll.triggerPrompt(prompt)
	AutoRoll.lastCollectAt = os.clock()
	AutoRoll.collectedCount += 1

	task.wait(0.35)
	if needWalk then
		AutoTrain.pausedByOther = false
	end

	AutoRoll.setStatus(string.format("เก็บผลสุ่มแล้ว (%d ครั้ง)", AutoRoll.collectedCount))
	return true
end

function AutoRoll.getPitySummary()
	local parts = {}
	local tiers = RollConfig and RollConfig.Tiers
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

function AutoRoll.getTraitRerolls()
	local freeR = tonumber(LocalPlayer:GetAttribute("TraitRerolls")) or 0
	local paidR = tonumber(LocalPlayer:GetAttribute("PaidTraitRerolls")) or 0
	return freeR + paidR
end

function AutoRoll.stepLoop()
	if not ROLL_CFG.ENABLED and not ROLL_CFG.AUTO_TRAIT_ROLL then
		task.wait(0.4)
		return
	end

	if ROLL_CFG.ENABLED then
		local state = LocalPlayer:GetAttribute("RollState")
		if state == "Held" then
			if (os.clock() - AutoRoll.lastCollectAt) >= ROLL_CFG.COLLECT_COOLDOWN then
				AutoRoll.collectNow()
			end
		elseif state == "Rolling" then
			AutoRoll.setStatus("กำลังสุ่มอาวุธใน Core Reactor...")
		else
			AutoRoll.setStatus("รอเครื่อง Roll พร้อม (" .. tostring(state or "Idle") .. ")")
		end
	end

	if ROLL_CFG.AUTO_TRAIT_ROLL and TraitAction then
		local rerolls = AutoRoll.getTraitRerolls()
		if rerolls > 0 and (os.clock() - AutoRoll.lastTraitAt) >= ROLL_CFG.TRAIT_INTERVAL then
			AutoRoll.lastTraitAt = os.clock()
			pcall(function()
				TraitAction:InvokeServer("Roll")
			end)
		elseif rerolls <= 0 then
			ROLL_CFG.AUTO_TRAIT_ROLL = false
			AutoRoll.setStatus("Trait Reroll หมดแล้ว (ปิดอัตโนมัติ)")
		end
	end

	task.wait(0.30)
end

-- =========================================================
-- [MODULE 3] AutoRankUp — เลื่อน Rank / Rebirth อัตโนมัติเมื่อ Power ครบ
-- =========================================================
local AutoRankUp = {
	lastAttemptAt = 0,
	busy = false,
	statusText = "ปิดอยู่",
}

function AutoRankUp.setStatus(text)
	if AutoRankUp.statusText ~= text then
		AutoRankUp.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoRankUp.getPower()
	local stats = LocalPlayer:FindFirstChild("Stats")
	local pwr = stats and stats:FindFirstChild("Power")
	if pwr and pwr:IsA("NumberValue") then
		return pwr.Value
	end
	return 0
end

function AutoRankUp.getRankInfo()
	local rc = RebirthConfig
	local rank = (rc and rc.Of) and rc.Of(LocalPlayer) or (tonumber(LocalPlayer:GetAttribute("Rebirths")) or 0)
	local nextReq = (rc and rc.Next) and rc.Next(rank) or nil
	local mult = (rc and rc.Multiplier) and rc.Multiplier(rank) or 1
	local nextMult = (rc and rc.Multiplier) and rc.Multiplier(rank + 1) or mult
	local rankName = (rc and rc.RankName) and tostring(rc.RankName(rank)) or ("Rank " .. tostring(rank))
	return rank, nextReq, mult, nextMult, rankName
end

function AutoRankUp.tryRankUp(force)
	if AutoRankUp.busy then
		return false
	end
	if not RebirthAction then
		AutoRankUp.setStatus("ไม่พบ RebirthAction Remote")
		return false
	end
	local now = os.clock()
	if not force and (now - AutoRankUp.lastAttemptAt) < RANK_CFG.DEBOUNCE_SEC then
		return false
	end

	local _, nextReq = AutoRankUp.getRankInfo()
	if RebirthConfig and not nextReq then
		AutoRankUp.setStatus("ถึง Rank สูงสุดแล้ว!")
		return false
	end

	local power = AutoRankUp.getPower()
	if nextReq and power < nextReq then
		if force then
			AutoRankUp.setStatus(string.format("Power ยังไม่พอ (%s / %s)", fmtNum(power), fmtNum(nextReq)))
		end
		return false
	end

	AutoRankUp.busy = true
	AutoRankUp.lastAttemptAt = now
	AutoRankUp.setStatus("กำลังเลื่อน Rank...")
	local ok, res = pcall(function()
		return RebirthAction:InvokeServer("Rebirth")
	end)
	AutoRankUp.busy = false

	if ok and type(res) == "table" and res.Ok then
		local rc = RebirthConfig
		local newRank = (rc and rc.Of) and rc.Of(LocalPlayer) or (tonumber(LocalPlayer:GetAttribute("Rebirths")) or 0)
		AutoRankUp.setStatus(string.format("Rank Up สำเร็จ → Rank %d!", newRank))
		return true
	end

	local reason = (ok and type(res) == "table" and res.Reason) and tostring(res.Reason) or "รอสักครู่"
	AutoRankUp.setStatus("Rank Up: " .. reason)
	return false
end

function AutoRankUp.stepLoop()
	if not RANK_CFG.ENABLED then
		task.wait(0.4)
		return
	end
	local _, nextReq = AutoRankUp.getRankInfo()
	if RebirthConfig and not nextReq then
		AutoRankUp.setStatus("ถึง Rank สูงสุดแล้ว!")
		task.wait(2.0)
		return
	end
	local power = AutoRankUp.getPower()
	if not nextReq or power >= nextReq then
		AutoRankUp.tryRankUp(false)
	else
		local pct = math.clamp((power / math.max(1, nextReq)) * 100, 0, 100)
		AutoRankUp.setStatus(string.format("รอ Power ครบ (%.1f%%)", pct))
	end
	task.wait(RANK_CFG.CHECK_INTERVAL)
end

-- =========================================================
-- [MODULE 4] AutoHub UI — หน้าต่างแท็บ 3 โหมด + ปุ่มลอย + F6
-- =========================================================
local oldGui = PlayerGui:FindFirstChild(GUI_NAME)
if oldGui then
	oldGui:Destroy()
end

local gui = make("ScreenGui", {
	Name = GUI_NAME,
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 100,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, PlayerGui)

local openBtn = make("TextButton", {
	Name = "ToggleHubBtn",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -86, 0, 12),
	Size = UDim2.fromOffset(118, 34),
	BackgroundColor3 = PALETTE.Panel,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	Text = "⚡ Auto Hub",
	TextSize = 13,
	TextColor3 = PALETTE.TextMain,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, openBtn)
make("UIStroke", { Color = PALETTE.Accent, Thickness = 1.4 }, openBtn)

local badge = make("TextLabel", {
	Name = "Badge",
	Visible = false,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 4, 0, -6),
	Size = UDim2.fromOffset(40, 16),
	BackgroundColor3 = PALETTE.On,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "0 ON",
	TextSize = 9,
	TextColor3 = PALETTE.TextMain,
	ZIndex = 5,
}, openBtn)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)

local panel = make("Frame", {
	Name = "HubPanel",
	Visible = true,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(370, 320),
	BackgroundColor3 = PALETTE.Panel,
	BorderSizePixel = 0,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1.6 }, panel)

local header = make("Frame", {
	Size = UDim2.new(1, 0, 0, 42),
	BackgroundColor3 = PALETTE.Bg,
	BorderSizePixel = 0,
}, panel)
make("UICorner", { CornerRadius = UDim.new(0, 14) }, header)

make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 0),
	Size = UDim2.new(1, -56, 1, 0),
	Font = Enum.Font.GothamBold,
	Text = "⚡ Auto Hub v2.1",
	TextSize = 15,
	TextColor3 = PALETTE.Accent,
	TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local closeBtn = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -8, 0.5, 0),
	Size = UDim2.fromOffset(28, 28),
	BackgroundColor3 = PALETTE.Card,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "X",
	TextSize = 13,
	TextColor3 = PALETTE.TextMain,
}, header)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, closeBtn)

local tabBar = make("Frame", {
	Position = UDim2.fromOffset(12, 48),
	Size = UDim2.new(1, -24, 0, 30),
	BackgroundTransparency = 1,
}, panel)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)

local body = make("Frame", {
	Position = UDim2.fromOffset(12, 86),
	Size = UDim2.new(1, -24, 1, -98),
	BackgroundTransparency = 1,
}, panel)

local function makeTabBtn(order, label)
	local b = make("TextButton", {
		LayoutOrder = order,
		Size = UDim2.new(1 / 3, -4, 1, 0),
		BackgroundColor3 = PALETTE.Card,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		Text = label,
		TextSize = 12,
		TextColor3 = PALETTE.TextSub,
	}, tabBar)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
	return b
end

local function makePage(name)
	local p = make("Frame", {
		Name = name,
		Visible = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, body)
	make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, p)
	return p
end

local tabTrainBtn = makeTabBtn(1, "🥊 Train")
local tabRollBtn = makeTabBtn(2, "🎲 Roll")
local tabRankBtn = makeTabBtn(3, "⬆️ Rank")

local trainPage = makePage("Page_train")
local rollPage = makePage("Page_roll")
local rankPage = makePage("Page_rank")

-- Tab 1: Train UI
local trainCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 56),
	BackgroundColor3 = PALETTE.Card,
	BorderSizePixel = 0,
}, trainPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, trainCard)
make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1 }, trainCard)

local trainInfoLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 6),
	Size = UDim2.new(1, -20, 0, 16),
	Font = Enum.Font.GothamBold,
	Text = "Bag #1 · Ore: 0",
	TextSize = 11,
	TextColor3 = PALETTE.TextSub,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, trainCard)

local trainStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 26),
	Size = UDim2.new(1, -20, 0, 22),
	Font = Enum.Font.GothamBold,
	Text = AutoTrain.statusText,
	TextSize = 13,
	TextColor3 = PALETTE.Accent,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, trainCard)

local toggleTrainBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = PALETTE.TextMain,
}, trainPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleTrainBtn)
local trainStroke = make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1.2 }, toggleTrainBtn)

local trainSubRow = make("Frame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, trainPage)
make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, trainSubRow)

local boostBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = PALETTE.TextMain,
}, trainSubRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, boostBtn)

local upgradeBagBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = PALETTE.TextMain,
}, trainSubRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, upgradeBagBtn)

local trainActRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, trainPage)
make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, trainActRow)

local walkBagBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -3, 1, 0),
	BackgroundColor3 = PALETTE.BtnAlt,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "เดินไปกระสอบ",
	TextSize = 11,
	TextColor3 = PALETTE.TextMain,
}, trainActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, walkBagBtn)

local stopTrainBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -3, 1, 0),
	BackgroundColor3 = PALETTE.BtnAlt,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "หยุดซ้อมตอนนี้",
	TextSize = 11,
	TextColor3 = PALETTE.Warn,
}, trainActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, stopTrainBtn)

make("TextLabel", {
	LayoutOrder = 5,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundTransparency = 1,
	TextWrapped = true,
	Font = Enum.Font.Gotham,
	Text = "เชื่อมต่อกระสอบซ้อมบนยานอัตโนมัติ (ใช้ลูปชกจริงของ TrainClient ไม่สแปม Remote)",
	TextSize = 10,
	TextColor3 = PALETTE.TextSub,
}, trainPage)

-- Tab 2: Roll UI
local rollCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 68),
	BackgroundColor3 = PALETTE.Card,
	BorderSizePixel = 0,
}, rollPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, rollCard)
make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1 }, rollCard)

local rollMetaLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 5),
	Size = UDim2.new(1, -20, 0, 15),
	Font = Enum.Font.GothamBold,
	Text = "Reactor Lv.1 · Last: -",
	TextSize = 11,
	TextColor3 = PALETTE.TextSub,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, rollCard)

local rollPityLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 22),
	Size = UDim2.new(1, -20, 0, 15),
	Font = Enum.Font.Gotham,
	Text = "Pity: -",
	TextSize = 10,
	TextColor3 = PALETTE.Gold,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, rollCard)

local rollStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 41),
	Size = UDim2.new(1, -20, 0, 20),
	Font = Enum.Font.GothamBold,
	Text = AutoRoll.statusText,
	TextSize = 12,
	TextColor3 = PALETTE.Accent,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, rollCard)

local toggleRollBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = PALETTE.TextMain,
}, rollPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleRollBtn)
local rollStroke = make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1.2 }, toggleRollBtn)

local rollRow = make("Frame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, rollPage)
make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, rollRow)

local collectRollBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.48, -3, 1, 0),
	BackgroundColor3 = PALETTE.BtnAlt,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "เก็บผลสุ่มตอนนี้",
	TextSize = 11,
	TextColor3 = PALETTE.TextMain,
}, rollRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, collectRollBtn)

local traitRollBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.52, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = PALETTE.TextMain,
}, rollRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, traitRollBtn)

make("TextLabel", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundTransparency = 1,
	TextWrapped = true,
	Font = Enum.Font.Gotham,
	Text = "เก็บอาวุธอัตโนมัติเมื่อ Core Reactor สุ่มเสร็จ (RollState = Held) แล้วกลับไปซ้อมต่อให้เอง",
	TextSize = 10,
	TextColor3 = PALETTE.TextSub,
}, rollPage)

-- Tab 3: Rank Up UI
local rankCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 74),
	BackgroundColor3 = PALETTE.Card,
	BorderSizePixel = 0,
}, rankPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, rankCard)
make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1 }, rankCard)

local rankLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 6),
	Size = UDim2.new(1, -20, 0, 16),
	Font = Enum.Font.GothamBold,
	Text = "Rank 0 (x1.00)",
	TextSize = 11,
	TextColor3 = PALETTE.Gold,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, rankCard)

local rankBarBg = make("Frame", {
	Position = UDim2.fromOffset(10, 26),
	Size = UDim2.new(1, -20, 0, 14),
	BackgroundColor3 = PALETTE.Bg,
	BorderSizePixel = 0,
	ClipsDescendants = true,
}, rankCard)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, rankBarBg)

local rankBarFill = make("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = PALETTE.On,
	BorderSizePixel = 0,
}, rankBarBg)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, rankBarFill)

local rankBarText = make("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Font = Enum.Font.GothamBold,
	Text = "0 / 0",
	TextSize = 10,
	TextColor3 = PALETTE.TextMain,
	ZIndex = 2,
}, rankBarBg)

local rankStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 46),
	Size = UDim2.new(1, -20, 0, 20),
	Font = Enum.Font.GothamBold,
	Text = AutoRankUp.statusText,
	TextSize = 12,
	TextColor3 = PALETTE.Accent,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, rankCard)

local toggleRankBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = PALETTE.TextMain,
}, rankPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleRankBtn)
local rankStroke = make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1.2 }, toggleRankBtn)

local rankNowBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundColor3 = PALETTE.BtnAlt,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "⬆️ Rank Up ตอนนี้",
	TextSize = 12,
	TextColor3 = PALETTE.Gold,
}, rankPage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, rankNowBtn)

make("TextLabel", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
	TextWrapped = true,
	Font = Enum.Font.Gotham,
	Text = "เลื่อน Rank อัตโนมัติทันทีเมื่อ Power ถึงเกณฑ์ของ RebirthConfig (รีเซ็ตเฉพาะ Power ตามระบบเกม)",
	TextSize = 10,
	TextColor3 = PALETTE.TextSub,
}, rankPage)

-- Tab selection & refresh
local activeTab = "train"
local function selectTab(id)
	activeTab = id
	trainPage.Visible = (id == "train")
	rollPage.Visible = (id == "roll")
	rankPage.Visible = (id == "rank")

	tabTrainBtn.BackgroundColor3 = (id == "train") and PALETTE.AccentDim or PALETTE.Card
	tabTrainBtn.TextColor3 = (id == "train") and PALETTE.TextMain or PALETTE.TextSub
	tabRollBtn.BackgroundColor3 = (id == "roll") and PALETTE.AccentDim or PALETTE.Card
	tabRollBtn.TextColor3 = (id == "roll") and PALETTE.TextMain or PALETTE.TextSub
	tabRankBtn.BackgroundColor3 = (id == "rank") and PALETTE.AccentDim or PALETTE.Card
	tabRankBtn.TextColor3 = (id == "rank") and PALETTE.TextMain or PALETTE.TextSub
end

refreshUI = function()
	-- Train
	local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
	local bars = TrainConfig and TrainConfig.Bars
	local bar = bars and bars[math.clamp(tier, 1, #bars)]
	local barName = bar and tostring(bar.Name) or ("Tier " .. tostring(tier))
	local pwrRep = (bar and bar.PowerPerRep) and fmtNum(bar.PowerPerRep) or "?"
	trainInfoLbl.Text = string.format("Bag #%d %s (+%s/rep) · Ore: %s", tier, barName, pwrRep, fmtNum(AutoTrain.getOre()))
	trainStatusLbl.Text = AutoTrain.statusText

	if TRAIN_CFG.ENABLED then
		toggleTrainBtn.BackgroundColor3 = PALETTE.On
		trainStroke.Color = PALETTE.OnBright
		toggleTrainBtn.Text = "● Auto Train: เปิดใช้งาน"
	else
		toggleTrainBtn.BackgroundColor3 = PALETTE.Off
		trainStroke.Color = PALETTE.OffBright
		toggleTrainBtn.Text = "○ Auto Train: ปิดอยู่"
	end
	boostBtn.BackgroundColor3 = TRAIN_CFG.AUTO_CLAIM_BOOST and PALETTE.AccentDim or PALETTE.BtnAlt
	boostBtn.Text = TRAIN_CFG.AUTO_CLAIM_BOOST and "เก็บ Boost: เปิด" or "เก็บ Boost: ปิด"
	upgradeBagBtn.BackgroundColor3 = TRAIN_CFG.AUTO_UPGRADE_BAG and PALETTE.AccentDim or PALETTE.BtnAlt
	upgradeBagBtn.Text = TRAIN_CFG.AUTO_UPGRADE_BAG and "ซื้อกระสอบ: เปิด" or "ซื้อกระสอบ: ปิด"

	-- Roll
	local lv = (RollConfig and RollConfig.Level) and RollConfig.Level(LocalPlayer) or (tonumber(LocalPlayer:GetAttribute("RollLevel")) or 1)
	local resId = LocalPlayer:GetAttribute("RollResult")
	local resName = "-"
	if typeof(resId) == "string" and #resId > 0 then
		local entry = WeaponMenu and WeaponMenu.ById and WeaponMenu.ById[resId]
		resName = (entry and entry.Name) and tostring(entry.Name) or resId
	end
	rollMetaLbl.Text = string.format("Reactor Lv.%d · State: %s · Last: %s", lv, tostring(LocalPlayer:GetAttribute("RollState") or "Idle"), resName)
	rollPityLbl.Text = AutoRoll.getPitySummary()
	rollStatusLbl.Text = AutoRoll.statusText
	if ROLL_CFG.ENABLED then
		toggleRollBtn.BackgroundColor3 = PALETTE.On
		rollStroke.Color = PALETTE.OnBright
		toggleRollBtn.Text = "● Auto Roll Collect: เปิดใช้งาน"
	else
		toggleRollBtn.BackgroundColor3 = PALETTE.Off
		rollStroke.Color = PALETTE.OffBright
		toggleRollBtn.Text = "○ Auto Roll Collect: ปิดอยู่"
	end
	local rerolls = AutoRoll.getTraitRerolls()
	traitRollBtn.BackgroundColor3 = ROLL_CFG.AUTO_TRAIT_ROLL and PALETTE.AccentDim or PALETTE.BtnAlt
	traitRollBtn.Text = string.format("Trait Roll (%d): %s", rerolls, ROLL_CFG.AUTO_TRAIT_ROLL and "ON" or "OFF")

	-- Rank Up
	local rank, nextReq, mult, nextMult, rankName = AutoRankUp.getRankInfo()
	local power = AutoRankUp.getPower()
	if nextReq then
		local ratio = math.clamp(power / math.max(1, nextReq), 0, 1)
		rankBarFill.Size = UDim2.fromScale(ratio, 1)
		rankBarFill.BackgroundColor3 = (ratio >= 1) and PALETTE.Gold or PALETTE.On
		rankBarText.Text = string.format("%s / %s (%.0f%%)", fmtNum(power), fmtNum(nextReq), ratio * 100)
		rankLbl.Text = string.format("Rank %d · %s (x%.2f → x%.2f)", rank, rankName, mult, nextMult)
	else
		rankBarFill.Size = UDim2.fromScale(1, 1)
		rankBarFill.BackgroundColor3 = PALETTE.Gold
		rankBarText.Text = "MAX RANK"
		rankLbl.Text = string.format("Rank %d · %s (x%.2f · MAX)", rank, rankName, mult)
	end
	rankStatusLbl.Text = AutoRankUp.statusText
	if RANK_CFG.ENABLED then
		toggleRankBtn.BackgroundColor3 = PALETTE.On
		rankStroke.Color = PALETTE.OnBright
		toggleRankBtn.Text = "● Auto Rank Up: เปิดใช้งาน"
	else
		toggleRankBtn.BackgroundColor3 = PALETTE.Off
		rankStroke.Color = PALETTE.OffBright
		toggleRankBtn.Text = "○ Auto Rank Up: ปิดอยู่"
	end

	-- Badge count
	local activeCount = (TRAIN_CFG.ENABLED and 1 or 0)
		+ ((ROLL_CFG.ENABLED or ROLL_CFG.AUTO_TRAIT_ROLL) and 1 or 0)
		+ (RANK_CFG.ENABLED and 1 or 0)
	badge.Visible = activeCount > 0
	badge.Text = tostring(activeCount) .. " ON"
end

local settingsHeaderBtn = nil
local function mountSettingsHeaderBtn()
	local settingsGui = PlayerGui:FindFirstChild("Settings")
	local holder = settingsGui and settingsGui:FindFirstChild("Holder")
	local sPanel = holder and holder:FindFirstChild("Panel")
	local sHeader = sPanel and sPanel:FindFirstChild("Header")
	if not sHeader or not sHeader:IsA("GuiObject") then
		return
	end
	local existing = sHeader:FindFirstChild("AutoHubHeaderBtn")
	if existing then
		existing:Destroy()
	end
	local btn = make("TextButton", {
		Name = "AutoHubHeaderBtn",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -86, 0.5, 0),
		Size = UDim2.fromOffset(190, 54),
		BackgroundColor3 = PALETTE.AccentDim,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		Text = "⚡ Auto Hub",
		TextSize = 26,
		TextColor3 = PALETTE.TextMain,
		ZIndex = 9,
	}, sHeader)
	make("UICorner", { CornerRadius = UDim.new(0, 10) }, btn)
	make("UIStroke", { Color = PALETTE.Accent, Thickness = 2 }, btn)
	settingsHeaderBtn = btn
	table.insert(connections, btn.Activated:Connect(function()
		local ps = LocalPlayer:FindFirstChild("PlayerScripts")
		local toggleSettings = ps and ps:FindFirstChild("ToggleSettings")
		if toggleSettings and toggleSettings:IsA("BindableEvent") then
			toggleSettings:Fire()
		elseif settingsGui and settingsGui:IsA("ScreenGui") then
			settingsGui.Enabled = false
		end
		panel.Visible = true
		refreshUI()
	end))
end
mountSettingsHeaderBtn()
table.insert(connections, PlayerGui.ChildAdded:Connect(function(child)
	if child.Name == "Settings" then
		task.delay(0.2, mountSettingsHeaderBtn)
	end
end))

-- =========================================================
-- LIFECYCLE / CONNECTIONS / KILL HOOK
-- =========================================================
local function stopAll()
	if not running then
		return
	end
	running = false
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
	for _, th in ipairs(threads) do
		pcall(task.cancel, th)
	end
	table.clear(threads)
	local _, hum, hrp = getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
	end
	if settingsHeaderBtn and settingsHeaderBtn.Parent then
		settingsHeaderBtn:Destroy()
		settingsHeaderBtn = nil
	end
	if gui and gui.Parent then
		gui:Destroy()
	end
	if _G[CLEANUP_KEY] == stopAll then
		_G[CLEANUP_KEY] = nil
	end
	pcall(function()
		local genv = getgenv()
		if type(genv) == "table" and genv[CLEANUP_KEY] == stopAll then
			genv[CLEANUP_KEY] = nil
		end
	end)
end

_G[CLEANUP_KEY] = stopAll
pcall(function()
	local genv = getgenv()
	if type(genv) == "table" then
		genv[CLEANUP_KEY] = stopAll
	end
end)

table.insert(connections, openBtn.Activated:Connect(function()
	panel.Visible = not panel.Visible
	if panel.Visible then
		refreshUI()
	end
end))
table.insert(connections, closeBtn.Activated:Connect(function()
	panel.Visible = false
end))
table.insert(connections, tabTrainBtn.Activated:Connect(function()
	selectTab("train")
	refreshUI()
end))
table.insert(connections, tabRollBtn.Activated:Connect(function()
	selectTab("roll")
	refreshUI()
end))
table.insert(connections, tabRankBtn.Activated:Connect(function()
	selectTab("rank")
	refreshUI()
end))
table.insert(connections, toggleTrainBtn.Activated:Connect(function()
	TRAIN_CFG.ENABLED = not TRAIN_CFG.ENABLED
	AutoTrain.statusText = TRAIN_CFG.ENABLED and "กำลังเชื่อมต่อกระสอบซ้อม..." or "ปิดอยู่"
	refreshUI()
end))
table.insert(connections, boostBtn.Activated:Connect(function()
	TRAIN_CFG.AUTO_CLAIM_BOOST = not TRAIN_CFG.AUTO_CLAIM_BOOST
	refreshUI()
end))
table.insert(connections, upgradeBagBtn.Activated:Connect(function()
	TRAIN_CFG.AUTO_UPGRADE_BAG = not TRAIN_CFG.AUTO_UPGRADE_BAG
	refreshUI()
end))
table.insert(connections, walkBagBtn.Activated:Connect(function()
	task.spawn(function()
		local bag, base = AutoTrain.findMyPunchBag()
		if bag and base and AutoTrain.walkToBag(base) and TrainStart then
			pcall(function()
				TrainStart:FireServer(bag)
			end)
		end
	end)
end))
table.insert(connections, stopTrainBtn.Activated:Connect(function()
	TRAIN_CFG.ENABLED = false
	AutoTrain.stopTrainingNow()
	AutoTrain.setStatus("ปิดอยู่")
end))
table.insert(connections, toggleRollBtn.Activated:Connect(function()
	ROLL_CFG.ENABLED = not ROLL_CFG.ENABLED
	if not ROLL_CFG.ENABLED and not ROLL_CFG.AUTO_TRAIT_ROLL then
		AutoRoll.statusText = "ปิดอยู่"
	end
	refreshUI()
end))
table.insert(connections, collectRollBtn.Activated:Connect(function()
	task.spawn(AutoRoll.collectNow)
end))
table.insert(connections, traitRollBtn.Activated:Connect(function()
	ROLL_CFG.AUTO_TRAIT_ROLL = not ROLL_CFG.AUTO_TRAIT_ROLL
	refreshUI()
end))
table.insert(connections, toggleRankBtn.Activated:Connect(function()
	RANK_CFG.ENABLED = not RANK_CFG.ENABLED
	AutoRankUp.statusText = RANK_CFG.ENABLED and "กำลังตรวจสอบ Power..." or "ปิดอยู่"
	refreshUI()
end))
table.insert(connections, rankNowBtn.Activated:Connect(function()
	task.spawn(function()
		AutoRankUp.tryRankUp(true)
	end)
end))

if TrainBoostOffer and TrainBoostClaim then
	table.insert(connections, TrainBoostOffer.OnClientEvent:Connect(function(offer)
		if not running or not TRAIN_CFG.AUTO_CLAIM_BOOST then
			return
		end
		if type(offer) == "table" and offer.Id ~= nil then
			task.delay(0.35 + math.random() * 0.30, function()
				if running and TRAIN_CFG.AUTO_CLAIM_BOOST then
					pcall(function()
						TrainBoostClaim:FireServer(offer.Id)
					end)
				end
			end)
		end
	end))
end

for _, attrName in ipairs({ "TrainingBar", "BarTier", "RollState", "RollResult", "Rebirths", "TraitRerolls" }) do
	table.insert(connections, LocalPlayer:GetAttributeChangedSignal(attrName):Connect(function()
		if panel.Visible then
			refreshUI()
		end
	end))
end

local statsFolder = LocalPlayer:FindFirstChild("Stats")
local powerVal = statsFolder and statsFolder:FindFirstChild("Power")
if powerVal and powerVal:IsA("NumberValue") then
	table.insert(connections, powerVal:GetPropertyChangedSignal("Value"):Connect(function()
		if panel.Visible then
			refreshUI()
		end
	end))
end

if GUI_TOGGLE_KEY then
	table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
		if gp or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == GUI_TOGGLE_KEY then
			panel.Visible = not panel.Visible
			if panel.Visible then
				refreshUI()
			end
		end
	end))
end

selectTab("train")
refreshUI()

table.insert(threads, task.spawn(function()
	while running do
		AutoTrain.stepLoop()
	end
end))
table.insert(threads, task.spawn(function()
	while running do
		AutoRoll.stepLoop()
	end
end))
table.insert(threads, task.spawn(function()
	while running do
		AutoRankUp.stepLoop()
	end
end))
