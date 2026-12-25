--!strict
--[[
	AutoRankUp Module v3.0 (Destroy Planets for Powers)
	- Monitors LocalPlayer.Stats.Power vs RebirthConfig.Next(rank)
	- Invokes Remotes.RebirthAction:InvokeServer("Rebirth") immediately on threshold
	- Non-blocking background service (works seamlessly with Train / Combat / Events)
]]

local Utils = require(script.Parent.Parent.core.Utils)

local AutoRankUp = {}
AutoRankUp.__index = AutoRankUp

export type Config = {
	ENABLED: boolean,
	CHECK_INTERVAL: number,
	DEBOUNCE_SEC: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	CHECK_INTERVAL = 0.6,
	DEBOUNCE_SEC = 1.5,
}

function AutoRankUp.new(orchestrator: any, overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		orch = orchestrator,
		config = cfg :: Config,
		rebirthConfig = Utils.getShared("RebirthConfig", 5),
		rebirthAction = Utils.getRemote("RebirthAction", 3) :: RemoteFunction?,
		lastAttemptAt = 0,
		busy = false,
		statusText = "ปิดอยู่",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoRankUp)

	return self
end

function AutoRankUp:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoRankUp:getRankInfo(): (number, number?, number, number, string)
	local rc = self.rebirthConfig
	local rank = self.orch:getRank()
	local nextReq = if rc and rc.Next then rc.Next(rank) else nil
	local mult = if rc and rc.Multiplier then rc.Multiplier(rank) else 1
	local nextMult = if rc and rc.Multiplier then rc.Multiplier(rank + 1) else mult
	local rankName = if rc and rc.RankName then tostring(rc.RankName(rank)) else ("Rank " .. tostring(rank))
	return rank, nextReq, mult, nextMult, rankName
end

function AutoRankUp:tryRankUp(force: boolean?): boolean
	if self.busy then
		return false
	end
	local now = os.clock()
	if not force and (now - self.lastAttemptAt) < self.config.DEBOUNCE_SEC then
		return false
	end

	local _, nextReq = self:getRankInfo()
	if not nextReq then
		self:setStatus("ถึง Rank สูงสุดแล้ว!")
		return false
	end

	local power = self.orch:getPower()
	if power < nextReq then
		if force then
			self:setStatus(string.format("Power ยังไม่พอ (%s / %s)", Utils.fmtNum(power), Utils.fmtNum(nextReq)))
		end
		return false
	end

	if not self.rebirthAction then
		self:setStatus("ไม่พบ RebirthAction Remote")
		return false
	end

	self.busy = true
	self.lastAttemptAt = now
	self:setStatus("กำลังเลื่อน Rank...")
	local ok, res = pcall(function()
		return (self.rebirthAction :: RemoteFunction):InvokeServer("Rebirth")
	end)
	self.busy = false

	if ok and type(res) == "table" and res.Ok then
		self:setStatus(string.format("Rank Up สำเร็จ → Rank %d!", self.orch:getRank()))
		return true
	end

	local reason = if ok and type(res) == "table" and res.Reason then tostring(res.Reason) else "รอสักครู่"
	self:setStatus("Rank Up: " .. reason)
	return false
end

function AutoRankUp:stepLoop()
	if not self.config.ENABLED then
		task.wait(0.4)
		return
	end

	local _, nextReq = self:getRankInfo()
	if not nextReq then
		self:setStatus("ถึง Rank สูงสุดแล้ว!")
		task.wait(2.0)
		return
	end

	local power = self.orch:getPower()
	if power >= nextReq then
		self:tryRankUp(false)
	else
		local pct = math.clamp((power / math.max(1, nextReq)) * 100, 0, 100)
		self:setStatus(string.format("รอ Power ครบ (%.1f%%)", pct))
	end

	task.wait(self.config.CHECK_INTERVAL)
end

function AutoRankUp:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		self:setStatus("ปิดอยู่")
	else
		self:setStatus("กำลังตรวจสอบ Power...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoRankUp:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoRankUp:mountTab(page: ScrollingFrame, palette: any, onStateChanged: () -> ())
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local rankLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Rank 0 (x1.00)",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local barBg = make("Frame", {
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 14),
		BackgroundColor3 = palette.Bg,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, card)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, barBg)

	local barFill = make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = palette.On,
		BorderSizePixel = 0,
	}, barBg)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, barFill)

	local barText = make("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBold,
		Text = "0 / 0",
		TextSize = 10,
		TextColor3 = palette.TextMain,
		ZIndex = 2,
	}, barBg)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 46),
		Size = UDim2.new(1, -20, 0, 20),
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

	local nowBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "⬆️ Rank Up ตอนนี้",
		TextSize = 12,
		TextColor3 = palette.Gold,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, nowBtn)

	make("TextLabel", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "เลื่อน Rank อัตโนมัติทันทีเมื่อ Power ถึงเกณฑ์ของ RebirthConfig (รีเซ็ตเฉพาะ Power แต่คูณทั้ง Power & Ore ถาวร)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, nowBtn.Activated:Connect(function()
		task.spawn(function()
			self:tryRankUp(true)
		end)
	end))

	return function()
		local rank, nextReq, mult, nextMult, rankName = self:getRankInfo()
		local power = self.orch:getPower()
		if nextReq then
			local ratio = math.clamp(power / math.max(1, nextReq), 0, 1)
			barFill.Size = UDim2.fromScale(ratio, 1)
			barFill.BackgroundColor3 = if ratio >= 1 then palette.Gold else palette.On
			barText.Text = string.format("%s / %s (%.0f%%)", Utils.fmtNum(power), Utils.fmtNum(nextReq), ratio * 100)
			rankLbl.Text = string.format("Rank %d · %s (x%.2f → x%.2f)", rank, rankName, mult, nextMult)
		else
			barFill.Size = UDim2.fromScale(1, 1)
			barFill.BackgroundColor3 = palette.Gold
			barText.Text = "MAX RANK"
			rankLbl.Text = string.format("Rank %d · %s (x%.2f · MAX)", rank, rankName, mult)
		end

		statusLbl.Text = self.statusText
		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Rank Up: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Rank Up: ปิดอยู่"
		end
	end
end

function AutoRankUp:start()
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

function AutoRankUp:destroy()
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

return AutoRankUp
