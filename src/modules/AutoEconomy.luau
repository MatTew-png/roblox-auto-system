--!strict
--[[
	AutoEconomy Module (Destroy Planets for Powers)
	- Zero-waste background claims & roadmap-optimal upgrades (non-blocking, runs alongside Train/Combat):
	  1) Questline auto-claim (QuestAction:InvokeServer("All") & ("Chest"))
	  2) Achievement auto-claim (AchievementClaim:InvokeServer("All"))
	  3) Daily / Playtime / Group rewards (RewardAction:InvokeServer("Daily" / "Play" / "Group"))
	  4) 1-Click Redeem All Active Codes (CodeConfig.List via RewardAction("Code", code))
	  5) Smart Auto Upgrade Tree (UpgradeAction("Buy", nodeId)) strictly following Shard ROI roadmap order
	  6) Auto Ship Upgrade Lv 1 -> 5 (ShipUpgrade:InvokeServer())
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoEconomy = {}
AutoEconomy.__index = AutoEconomy

export type Config = {
	ENABLED: boolean,
	AUTO_QUESTS: boolean,
	AUTO_ACHIEVEMENTS: boolean,
	AUTO_REWARDS: boolean,
	AUTO_UPGRADE_TREE: boolean,
	AUTO_SHIP_UPGRADE: boolean,
	POLL_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	AUTO_QUESTS = true,
	AUTO_ACHIEVEMENTS = true,
	AUTO_REWARDS = true,
	AUTO_UPGRADE_TREE = true,
	AUTO_SHIP_UPGRADE = true,
	POLL_INTERVAL = 2.5,
}

-- Roadmap-verified Shard ROI priority sequence (Finder +40% -> Core DPS -> Utility -> Cannon/Shells -> Weapons -> Mastery -> Endgame)
local UPGRADE_PRIORITY: { string } = {
	-- Phase 1: Shard ROI first (+40% Shard drop)
	"Flight1", "Run1", "Finder1", "Finder2",
	-- Phase 2: Core DPS multipliers
	"Attack1", "Attack2", "Attack3", "Attack4", "Attack5",
	"Crit1", "Crit2", "Crit3", "Crit4", "Crit5",
	"Echo1", "Echo2", "Echo3",
	"Cooldown1", "Cooldown2", "Cooldown3",
	-- Phase 3: Utility & Raid / Mobility
	"Reach1", "Reach2", "Reach3",
	"Raid1", "Raid2", "Dash1", "Dash2",
	"Flight2", "Flight3", "Run2", "Run3",
	-- Phase 4: Remaining DPS caps
	"Attack6", "Attack7", "Attack8",
	"Echo4", "Echo5",
	"Cooldown4", "Cooldown5",
	"Reach4", "Reach5", "Flight4", "Flight5",
	-- Phase 5: Ship Artillery (only bought if ShipLevel >= 3)
	"Cannon1", "Cannon2", "Cannon3", "Cannon4",
	"Shells1", "Shells2", "Shells3",
	-- Phase 6: All 11 base weapons -> unlocks free AllWeapons -> Mastery1..3
	"W_Fist", "W_Shrine", "W_Quake", "W_Arsenal", "W_Light",
	"W_StrikeShip", "W_Summoner", "W_Gravity", "W_Wukong", "W_Phoenix", "W_Titan",
	"Mastery1", "Mastery2", "Mastery3",
	-- Phase 7: Endgame / Evolved Weapons
	"W_GalaxyImpact", "W_ShakeTheWorld", "W_StealthBomber",
	"W_HeavenlySage", "W_WorldEater", "W_Gojo", "W_Sukuna",
}

function AutoEconomy.new(orchestrator: any, overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		orch = orchestrator,
		config = cfg :: Config,
		questConfig = Utils.getShared("QuestConfig", 5),
		rewardConfig = Utils.getShared("RewardConfig", 5),
		codeConfig = Utils.getShared("CodeConfig", 5),
		upgradeConfig = Utils.getShared("UpgradeConfig", 5),
		shipConfig = Utils.getShared("ShipConfig", 5),

		questAction = Utils.getRemote("QuestAction", 3) :: RemoteFunction?,
		achClaim = Utils.getRemote("AchievementClaim", 3) :: RemoteFunction?,
		rewardAction = Utils.getRemote("RewardAction", 3) :: RemoteFunction?,
		upgradeAction = Utils.getRemote("UpgradeAction", 3) :: RemoteFunction?,
		shipUpgrade = Utils.getRemote("ShipUpgrade", 3) :: RemoteFunction?,

		claimsTotal = 0,
		upgradesBought = 0,
		statusText = "ปิดอยู่",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoEconomy)

	return self
end

function AutoEconomy:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoEconomy:getOwnedUpgrades(): { [string]: boolean }
	local owned: { [string]: boolean } = { Core = true }
	for _, id in ipairs(Utils.decodeJsonList(LocalPlayer:GetAttribute("Upgrades"))) do
		if type(id) == "string" then
			owned[id] = true
		end
	end
	if self.upgradeConfig and self.upgradeConfig.AllWeapons and self.upgradeConfig.AllWeapons(owned) then
		owned["AllWeapons"] = true
	end
	return owned
end

function AutoEconomy:getNextOptimalUpgrade(): (string?, number?)
	local uc = self.upgradeConfig
	if not uc or type(uc.ById) ~= "table" or type(uc.CanBuy) ~= "function" then
		return nil, nil
	end
	local owned = self:getOwnedUpgrades()
	local shipLv = self.orch:getShipLevel()

	for _, id in ipairs(UPGRADE_PRIORITY) do
		if not owned[id] then
			-- Skip Cannon/Shells until Ship Lv 3
			local isArtillery = string.sub(id, 1, 6) == "Cannon" or string.sub(id, 1, 6) == "Shells"
			if not (isArtillery and shipLv < 3) then
				local node = uc.ById[id]
				if node and uc.CanBuy(owned, id) then
					return id, tonumber(node.Cost) or 0
				end
			end
		end
	end

	-- Fallback: any remaining buyable node not listed
	for id, node in pairs(uc.ById) do
		if not owned[id] and type(node) == "table" and not node.Bonus and uc.CanBuy(owned, id) then
			return id, tonumber(node.Cost) or 0
		end
	end
	return nil, nil
end

function AutoEconomy:tryClaimQuests(): boolean
	if not self.config.AUTO_QUESTS or not self.questAction or not self.questConfig then
		return false
	end
	local waiting = tonumber(LocalPlayer:GetAttribute("QuestsWaiting")) or 0
	if waiting > 0 then
		local ok, res = pcall(function()
			return (self.questAction :: RemoteFunction):InvokeServer("All")
		end)
		if ok and type(res) == "table" and res.Ok then
			self.claimsTotal += 1
			self:setStatus("เก็บเควสสำเร็จ ✓")
			return true
		end
		local okC, resC = pcall(function()
			return (self.questAction :: RemoteFunction):InvokeServer("Chest")
		end)
		if okC and type(resC) == "table" and resC.Ok then
			self.claimsTotal += 1
			self:setStatus("เปิดกล่อง Chapter เควสสำเร็จ ✓")
			return true
		end
	end
	return false
end

function AutoEconomy:tryClaimAchievements(): boolean
	if not self.config.AUTO_ACHIEVEMENTS or not self.achClaim then
		return false
	end
	local achieved = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Achieved"))
	local claimed = Utils.decodeJsonSet(LocalPlayer:GetAttribute("Claimed"))
	local hasPending = false
	for id, v in pairs(achieved) do
		if v == true and not claimed[id] then
			hasPending = true
			break
		end
	end
	if not hasPending then
		return false
	end
	local ok, res = pcall(function()
		return (self.achClaim :: RemoteFunction):InvokeServer("All")
	end)
	if ok and type(res) == "table" and res.Ok then
		self.claimsTotal += 1
		self:setStatus("เก็บ Achievement สำเร็จ ✓")
		return true
	end
	return false
end

function AutoEconomy:tryClaimRewards(): boolean
	if not self.config.AUTO_REWARDS or not self.rewardAction then
		return false
	end
	local now = workspace:GetServerTimeNow()
	local didAny = false

	-- Daily reward
	local dailyNext = tonumber(LocalPlayer:GetAttribute("DailyNext")) or 0
	if dailyNext <= now then
		local ok, res = pcall(function()
			return (self.rewardAction :: RemoteFunction):InvokeServer("Daily")
		end)
		if ok and type(res) == "table" and res.Ok then
			self.claimsTotal += 1
			self:setStatus("เก็บ Daily Reward สำเร็จ ✓")
			didAny = true
		end
	end

	-- Playtime rewards (1..4)
	if self.rewardConfig and type(self.rewardConfig.Playtime) == "table" then
		local playBase = tonumber(LocalPlayer:GetAttribute("PlayBase")) or 0
		local playStamp = tonumber(LocalPlayer:GetAttribute("PlayStamp")) or now
		local elapsed = playBase + math.max(0, now - playStamp)
		local claimed = Utils.decodeJsonSet(LocalPlayer:GetAttribute("PlayClaimed"))
		for idx, item in ipairs(self.rewardConfig.Playtime) do
			if not claimed[idx] and type(item.Seconds) == "number" and elapsed >= item.Seconds then
				local ok, res = pcall(function()
					return (self.rewardAction :: RemoteFunction):InvokeServer("Play", idx)
				end)
				if ok and type(res) == "table" and res.Ok then
					self.claimsTotal += 1
					self:setStatus(string.format("เก็บ Playtime #%d สำเร็จ ✓", idx))
					didAny = true
					task.wait(0.3)
				end
			end
		end
	end

	-- Group gift (10,000 Ore)
	if LocalPlayer:GetAttribute("GroupGiftClaimed") ~= true then
		local ok, res = pcall(function()
			return (self.rewardAction :: RemoteFunction):InvokeServer("Group")
		end)
		if ok and type(res) == "table" and res.Ok then
			self.claimsTotal += 1
			self:setStatus("เก็บ Group Gift 10,000 Ore สำเร็จ ✓")
			didAny = true
		end
	end

	return didAny
end

function AutoEconomy:redeemAllCodes(): number
	if not self.rewardAction then
		return 0
	end
	local codes: { string } = {}
	if self.codeConfig and type(self.codeConfig.List) == "table" then
		for _, entry in ipairs(self.codeConfig.List) do
			if type(entry.Code) == "string" then
				table.insert(codes, entry.Code)
			end
		end
	else
		codes = { "MINIUPDATE", "TRAITS", "TYFOR15KCCU", "SORRYFORDELAY" }
	end

	local redeemed = 0
	for _, code in ipairs(codes) do
		local ok, res = pcall(function()
			return (self.rewardAction :: RemoteFunction):InvokeServer("Code", code)
		end)
		if ok and type(res) == "table" and res.Ok then
			redeemed += 1
		end
		task.wait(1.1) -- Respect CodeConfig.Cooldown = 1
	end
	return redeemed
end

function AutoEconomy:tryBuyUpgradeTree(): boolean
	if not self.config.AUTO_UPGRADE_TREE or not self.upgradeAction then
		return false
	end
	local nextId, cost = self:getNextOptimalUpgrade()
	if not nextId or not cost then
		return false
	end
	local shards = self.orch:getShards()
	if shards < cost then
		return false
	end
	local ok, res = pcall(function()
		return (self.upgradeAction :: RemoteFunction):InvokeServer("Buy", nextId)
	end)
	if ok and type(res) == "table" and res.Ok then
		self.upgradesBought += 1
		self:setStatus(string.format("อัปต้นไม้: %s (-%d Shards) ✓", nextId, cost))
		return true
	end
	return false
end

function AutoEconomy:tryUpgradeShip(): boolean
	if not self.config.AUTO_SHIP_UPGRADE or not self.shipUpgrade or not self.shipConfig then
		return false
	end
	local lv = self.orch:getShipLevel()
	local maxLv = tonumber(self.shipConfig.MaxLevel) or 5
	if lv >= maxLv then
		return false
	end
	local nextDef = self.shipConfig.Levels and self.shipConfig.Levels[lv + 1]
	if not nextDef or type(nextDef.Cost) ~= "number" then
		return false
	end
	if self.orch:getOre() < nextDef.Cost then
		return false
	end
	local ok, res = pcall(function()
		return (self.shipUpgrade :: RemoteFunction):InvokeServer()
	end)
	if ok and type(res) == "table" and res.Ok then
		self:setStatus(string.format("อัปเกรดยาน → Lv.%d (%s) ✓", lv + 1, tostring(nextDef.Name)))
		return true
	end
	return false
end

function AutoEconomy:stepLoop()
	if not self.config.ENABLED then
		task.wait(0.5)
		return
	end

	local didWork = false
	if self:tryClaimQuests() then
		didWork = true
	end
	if self:tryClaimAchievements() then
		didWork = true
	end
	if self:tryClaimRewards() then
		didWork = true
	end
	if self:tryBuyUpgradeTree() then
		didWork = true
	end
	if self:tryUpgradeShip() then
		didWork = true
	end

	if not didWork then
		local nextId, cost = self:getNextOptimalUpgrade()
		if nextId and cost then
			self:setStatus(string.format("เฝ้าเก็บฟรี · โหนดถัดไป: %s (%d/%d Shards)", nextId, self.orch:getShards(), cost))
		else
			self:setStatus(string.format("เฝ้าเก็บฟรีอัตโนมัติ (เก็บแล้ว %d ครั้ง)", self.claimsTotal))
		end
	end

	task.wait(self.config.POLL_INTERVAL)
end

function AutoEconomy:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		self:setStatus("ปิดอยู่")
	else
		self:setStatus("กำลังตรวจสอบเควส & อัปเกรด...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoEconomy:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoEconomy:mountTab(page: ScrollingFrame, palette: any, onStateChanged: () -> ())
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

	local metaLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Shards: 0 · Ship Lv.1 · Claims: 0",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 24),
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

	-- Row 1: Quests + Achievements
	local r1 = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r1)
	local qBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, qBtn)
	local aBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, aBtn)

	-- Row 2: Rewards + Upgrade Tree
	local r2 = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r2)
	local rwBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, rwBtn)
	local trBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, trBtn)

	-- Row 3: Ship Upgrade + Redeem All Codes
	local r3 = make("Frame", { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r3)
	local shBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, shBtn)
	local cdBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.Purple, BorderSizePixel = 0, Font = Enum.Font.GothamBold, Text = "🎁 ใส่โค้ดฟรีทั้งหมด", TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, cdBtn)

	make("TextLabel", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "ลำดับอัป Tree อัตโนมัติตาม Roadmap: Finder (+40% Shard) → Attack/Crit/Echo/CD → Cannon (Lv3+) → Weapons → Mastery",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, qBtn.Activated:Connect(function()
		self.config.AUTO_QUESTS = not self.config.AUTO_QUESTS
		onStateChanged()
	end))
	table.insert(self.connections, aBtn.Activated:Connect(function()
		self.config.AUTO_ACHIEVEMENTS = not self.config.AUTO_ACHIEVEMENTS
		onStateChanged()
	end))
	table.insert(self.connections, rwBtn.Activated:Connect(function()
		self.config.AUTO_REWARDS = not self.config.AUTO_REWARDS
		onStateChanged()
	end))
	table.insert(self.connections, trBtn.Activated:Connect(function()
		self.config.AUTO_UPGRADE_TREE = not self.config.AUTO_UPGRADE_TREE
		onStateChanged()
	end))
	table.insert(self.connections, shBtn.Activated:Connect(function()
		self.config.AUTO_SHIP_UPGRADE = not self.config.AUTO_SHIP_UPGRADE
		onStateChanged()
	end))
	table.insert(self.connections, cdBtn.Activated:Connect(function()
		task.spawn(function()
			self:setStatus("กำลังใส่โค้ดทั้งหมด...")
			local n = self:redeemAllCodes()
			self:setStatus(string.format("ใส่โค้ดครบแล้ว (สำเร็จ %d โค้ด)", n))
		end)
	end))

	return function()
		local nextId, cost = self:getNextOptimalUpgrade()
		local nextTxt = if nextId then string.format("%s (%d)", nextId, cost or 0) else "MAX"
		metaLbl.Text = string.format("Shards: %s · Next Tree: %s · Ship Lv.%d", Utils.fmtNum(self.orch:getShards()), nextTxt, self.orch:getShipLevel())
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Economy & Tree: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Economy & Tree: ปิดอยู่"
		end

		qBtn.BackgroundColor3 = if self.config.AUTO_QUESTS then palette.AccentDim else palette.BtnAlt
		qBtn.Text = if self.config.AUTO_QUESTS then "เก็บเควส: เปิด" else "เก็บเควส: ปิด"

		aBtn.BackgroundColor3 = if self.config.AUTO_ACHIEVEMENTS then palette.AccentDim else palette.BtnAlt
		aBtn.Text = if self.config.AUTO_ACHIEVEMENTS then "เก็บ Achievement: เปิด" else "Achievement: ปิด"

		rwBtn.BackgroundColor3 = if self.config.AUTO_REWARDS then palette.AccentDim else palette.BtnAlt
		rwBtn.Text = if self.config.AUTO_REWARDS then "Daily/Playtime: เปิด" else "Daily/Playtime: ปิด"

		trBtn.BackgroundColor3 = if self.config.AUTO_UPGRADE_TREE then palette.AccentDim else palette.BtnAlt
		trBtn.Text = if self.config.AUTO_UPGRADE_TREE then "อัป Tree (ROI): เปิด" else "อัป Tree: ปิด"

		shBtn.BackgroundColor3 = if self.config.AUTO_SHIP_UPGRADE then palette.AccentDim else palette.BtnAlt
		shBtn.Text = if self.config.AUTO_SHIP_UPGRADE then "อัปยาน Lv1-5: เปิด" else "อัปยาน: ปิด"
	end
end

function AutoEconomy:start()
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

function AutoEconomy:destroy()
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

return AutoEconomy
