--[[
	AutoEconomy Module v3.1 — Executor-Safe & Non-Blocking (Destroy Planets for Powers)
	- Questline, Achievements, Daily/Playtime/Group Rewards, 1-Click All Codes
	- Smart Auto Upgrade Tree (Shard ROI roadmap order) + Auto Ship Upgrade Lv 1-5
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoEconomy = {}
AutoEconomy.__index = AutoEconomy

local DEFAULT_CONFIG = {
	ENABLED = false,
	AUTO_QUESTS = true,
	AUTO_ACHIEVEMENTS = true,
	AUTO_REWARDS = true,
	AUTO_UPGRADE_TREE = true,
	AUTO_SHIP_UPGRADE = true,
	POLL_INTERVAL = 1.6,
}

local UPGRADE_PRIORITY = {
	"Flight1", "Run1", "Finder1", "Finder2", "Finder3",
	"Attack1", "Attack2", "Attack3", "Attack4", "Attack5",
	"Crit1", "Crit2", "Crit3", "Crit4", "Crit5",
	"Echo1", "Echo2", "Echo3",
	"Cooldown1", "Cooldown2", "Cooldown3",
	"Reach1", "Reach2", "Reach3",
	"Raid1", "Raid2", "Dash1", "Dash2",
	"Flight2", "Flight3", "Run2", "Run3",
	"Attack6", "Attack7", "Attack8", "Attack9", "Attack10",
	"Crit6", "Crit7",
	"Echo4", "Echo5", "Echo6", "Echo7",
	"Cooldown4", "Cooldown5", "Cooldown6",
	"Dash3", "Raid3", "Raid4",
	"Reach4", "Reach5", "Flight4", "Flight5",
	"Cannon1", "Cannon2", "Cannon3", "Cannon4",
	"Shells1", "Shells2", "Shells3",
	"W_Fist", "W_Shrine", "W_Quake", "W_Arsenal", "W_Light",
	"W_StrikeShip", "W_Summoner", "W_Gravity", "W_Wukong", "W_Phoenix", "W_Titan",
	"Mastery1", "Mastery2", "Mastery3", "Mastery4", "Mastery5", "Mastery6",
	"W_GalaxyImpact", "W_ShakeTheWorld", "W_StealthBomber",
	"W_HeavenlySage", "W_WorldEater", "W_Gojo", "W_Sukuna", "W_Genesis",
}

function AutoEconomy.new(orchestrator, overrides)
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
		config = cfg,
		claimsTotal = 0,
		upgradesBought = 0,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoEconomy)
end

function AutoEconomy:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoEconomy:getOwnedUpgrades()
	local owned = { Core = true }
	for _, id in ipairs(Utils.decodeJsonList(LocalPlayer:GetAttribute("Upgrades"))) do
		if type(id) == "string" then
			owned[id] = true
		end
	end
	local uc = Utils.getShared("UpgradeConfig")
	if uc and uc.AllWeapons then
		local ok, res = pcall(uc.AllWeapons, owned)
		if ok and res then
			owned["AllWeapons"] = true
		end
	end
	return owned
end

function AutoEconomy:getNextOptimalUpgrade()
	local uc = Utils.getShared("UpgradeConfig")
	if not uc or type(uc.ById) ~= "table" or type(uc.CanBuy) ~= "function" then
		return nil, nil
	end
	local owned = self:getOwnedUpgrades()
	local shipLv = self.orch:getShipLevel()

	for _, id in ipairs(UPGRADE_PRIORITY) do
		if not owned[id] then
			local isArtillery = (string.sub(id, 1, 6) == "Cannon") or (string.sub(id, 1, 6) == "Shells")
			if not (isArtillery and shipLv < 3) then
				local node = uc.ById[id]
				if node and uc.CanBuy(owned, id) then
					return id, tonumber(node.Cost) or 0
				end
			end
		end
	end

	for id, node in pairs(uc.ById) do
		if not owned[id] and type(node) == "table" and not node.Bonus and uc.CanBuy(owned, id) then
			return id, tonumber(node.Cost) or 0
		end
	end
	return nil, nil
end

function AutoEconomy:tryClaimQuests()
	local questAction = Utils.getRemote("QuestAction")
	if not self.config.AUTO_QUESTS or not questAction then
		return false
	end

	local qc = Utils.getShared("QuestConfig")
	local claimedAny = false

	-- Drain loop: claims ALL ready tasks + Chapter Chests back-to-back (never leaves quests hanging!)
	for _ = 1, 8 do
		local didThisPass = false
		local hasReadyTask = false
		local allTasksClaimed = false
		local readyIndices = {}

		if qc and qc.State and qc.Chapters then
			local okS, chIdx, claimed = pcall(qc.State, LocalPlayer)
			local chapter = (okS and type(chIdx) == "number") and qc.Chapters[chIdx] or nil
			if chapter and type(chapter.Tasks) == "table" and type(claimed) == "table" then
				local totalTasks = #chapter.Tasks
				local claimedCount = 0
				for idx, taskDef in ipairs(chapter.Tasks) do
					local tIdx = taskDef.Index or idx
					if claimed[tIdx] then
						claimedCount = claimedCount + 1
					else
						local inTurn = (not qc.InTurn) or qc.InTurn(tIdx, claimed)
						local isDone = qc.IsDone and qc.IsDone(LocalPlayer, taskDef) or false
						if inTurn and isDone then
							hasReadyTask = true
							table.insert(readyIndices, tIdx)
						end
					end
				end
				if totalTasks > 0 and claimedCount >= totalTasks then
					allTasksClaimed = true
				end
			end
		end

		local waiting = tonumber(LocalPlayer:GetAttribute("QuestsWaiting")) or 0

		if hasReadyTask or waiting > 0 then
			local okA, resA = pcall(function()
				return questAction:InvokeServer("All")
			end)
			if okA and type(resA) == "table" and resA.Ok then
				self.claimsTotal = self.claimsTotal + 1
				self:setStatus("รับเควสทั้งหมดสำเร็จ ✓")
				claimedAny = true
				didThisPass = true
			else
				for _, tIdx in ipairs(readyIndices) do
					local okT, resT = pcall(function()
						return questAction:InvokeServer("Claim", tIdx)
					end)
					if okT and type(resT) == "table" and resT.Ok then
						self.claimsTotal = self.claimsTotal + 1
						self:setStatus(string.format("รับเควส #%d สำเร็จ ✓", tIdx))
						claimedAny = true
						didThisPass = true
					end
				end
			end
		end

		if allTasksClaimed or waiting > 0 then
			local okC, resC = pcall(function()
				return questAction:InvokeServer("Chest")
			end)
			if okC and type(resC) == "table" and resC.Ok then
				self.claimsTotal = self.claimsTotal + 1
				self:setStatus("เปิดกล่อง Chapter เควสสำเร็จ ✓")
				claimedAny = true
				didThisPass = true
			end
		end

		if not didThisPass then
			break
		end
		task.wait(0.22)
	end

	return claimedAny
end

function AutoEconomy:tryClaimAchievements()
	local achClaim = Utils.getRemote("AchievementClaim")
	if not self.config.AUTO_ACHIEVEMENTS or not achClaim then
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
		return achClaim:InvokeServer("All")
	end)
	if ok and type(res) == "table" and res.Ok then
		self.claimsTotal = self.claimsTotal + 1
		self:setStatus("เก็บ Achievement สำเร็จ ✓")
		return true
	end
	return false
end

function AutoEconomy:tryClaimRewards()
	local rewardAction = Utils.getRemote("RewardAction")
	if not self.config.AUTO_REWARDS or not rewardAction then
		return false
	end
	local now = workspace:GetServerTimeNow()
	local didAny = false

	local dailyNext = tonumber(LocalPlayer:GetAttribute("DailyNext")) or 0
	if dailyNext <= now then
		local ok, res = pcall(function()
			return rewardAction:InvokeServer("Daily")
		end)
		if ok and type(res) == "table" and res.Ok then
			self.claimsTotal = self.claimsTotal + 1
			self:setStatus("เก็บ Daily Reward สำเร็จ ✓")
			didAny = true
		end
	end

	local rewardConfig = Utils.getShared("RewardConfig")
	if rewardConfig and type(rewardConfig.Playtime) == "table" then
		local playBase = tonumber(LocalPlayer:GetAttribute("PlayBase")) or 0
		local playStamp = tonumber(LocalPlayer:GetAttribute("PlayStamp")) or now
		local elapsed = playBase + math.max(0, now - playStamp)
		local claimed = Utils.decodeJsonSet(LocalPlayer:GetAttribute("PlayClaimed"))
		for idx, item in ipairs(rewardConfig.Playtime) do
			if not claimed[idx] and type(item.Seconds) == "number" and elapsed >= item.Seconds then
				local ok, res = pcall(function()
					return rewardAction:InvokeServer("Play", idx)
				end)
				if ok and type(res) == "table" and res.Ok then
					self.claimsTotal = self.claimsTotal + 1
					self:setStatus(string.format("เก็บ Playtime #%d สำเร็จ ✓", idx))
					didAny = true
					task.wait(0.3)
				end
			end
		end
	end

	if LocalPlayer:GetAttribute("GroupGiftClaimed") ~= true then
		local ok, res = pcall(function()
			return rewardAction:InvokeServer("Group")
		end)
		if ok and type(res) == "table" and res.Ok then
			self.claimsTotal = self.claimsTotal + 1
			self:setStatus("เก็บ Group Gift 10,000 Ore สำเร็จ ✓")
			didAny = true
		end
	end

	return didAny
end

function AutoEconomy:redeemAllCodes()
	local rewardAction = Utils.getRemote("RewardAction")
	if not rewardAction then
		return 0
	end
	local codes = {}
	local codeConfig = Utils.getShared("CodeConfig")
	if codeConfig and type(codeConfig.List) == "table" then
		for _, entry in ipairs(codeConfig.List) do
			if type(entry.Code) == "string" then
				table.insert(codes, entry.Code)
			end
		end
	else
		codes = { "MERRYCHRISTMAS", "MIHUPD", "MINIUPDATE", "TRAITS", "TYFOR15KCCU", "SORRYFORDELAY" }
	end

	local redeemed = 0
	for _, code in ipairs(codes) do
		local ok, res = pcall(function()
			return rewardAction:InvokeServer("Code", code)
		end)
		if ok and type(res) == "table" and res.Ok then
			redeemed = redeemed + 1
		end
		task.wait(1.1)
	end
	return redeemed
end

function AutoEconomy:tryBuyUpgradeTree()
	local upgradeAction = Utils.getRemote("UpgradeAction")
	if not self.config.AUTO_UPGRADE_TREE or not upgradeAction then
		return false
	end
	local nextId, cost = self:getNextOptimalUpgrade()
	if not nextId or not cost then
		return false
	end
	if self.orch:getShards() < cost then
		return false
	end
	local ok, res = pcall(function()
		return upgradeAction:InvokeServer("Buy", nextId)
	end)
	if ok and type(res) == "table" and res.Ok then
		self.upgradesBought = self.upgradesBought + 1
		self:setStatus(string.format("อัปต้นไม้: %s (-%d Shards) ✓", nextId, cost))
		return true
	end
	return false
end

function AutoEconomy:tryUpgradeShip()
	local shipUpgrade = Utils.getRemote("ShipUpgrade")
	local shipConfig = Utils.getShared("ShipConfig")
	if not self.config.AUTO_SHIP_UPGRADE or not shipUpgrade or not shipConfig then
		return false
	end
	local lv = self.orch:getShipLevel()
	local maxLv = tonumber(shipConfig.MaxLevel) or 5
	if lv >= maxLv then
		return false
	end
	local nextDef = shipConfig.Levels and shipConfig.Levels[lv + 1]
	if not nextDef or type(nextDef.Cost) ~= "number" then
		return false
	end
	if self.orch:getOre() < nextDef.Cost then
		return false
	end
	local ok, res = pcall(function()
		return shipUpgrade:InvokeServer()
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

function AutoEconomy:setEnabled(nextState)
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

function AutoEconomy:isEnabled()
	return self.config.ENABLED
end

function AutoEconomy:mountTab(page, palette, onStateChanged)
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

	local r1 = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r1)
	local qBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, qBtn)
	local aBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, aBtn)

	local r2 = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r2)
	local rwBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, rwBtn)
	local trBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, trBtn)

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
		local nextTxt = nextId and string.format("%s (%d)", nextId, cost or 0) or "MAX"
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

		qBtn.BackgroundColor3 = self.config.AUTO_QUESTS and palette.AccentDim or palette.BtnAlt
		qBtn.Text = self.config.AUTO_QUESTS and "เก็บเควส: เปิด" or "เก็บเควส: ปิด"

		aBtn.BackgroundColor3 = self.config.AUTO_ACHIEVEMENTS and palette.AccentDim or palette.BtnAlt
		aBtn.Text = self.config.AUTO_ACHIEVEMENTS and "เก็บ Achievement: เปิด" or "Achievement: ปิด"

		rwBtn.BackgroundColor3 = self.config.AUTO_REWARDS and palette.AccentDim or palette.BtnAlt
		rwBtn.Text = self.config.AUTO_REWARDS and "Daily/Playtime: เปิด" or "Daily/Playtime: ปิด"

		trBtn.BackgroundColor3 = self.config.AUTO_UPGRADE_TREE and palette.AccentDim or palette.BtnAlt
		trBtn.Text = self.config.AUTO_UPGRADE_TREE and "อัป Tree (ROI): เปิด" or "อัป Tree: ปิด"

		shBtn.BackgroundColor3 = self.config.AUTO_SHIP_UPGRADE and palette.AccentDim or palette.BtnAlt
		shBtn.Text = self.config.AUTO_SHIP_UPGRADE and "อัปยาน Lv1-5: เปิด" or "อัปยาน: ปิด"
	end
end

function AutoEconomy:start()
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
				warn("[AutoEconomy] " .. tostring(err))
				task.wait(1)
			end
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
