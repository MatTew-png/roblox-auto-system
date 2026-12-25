--[[
	Dashboard Module v3.1 — Master Autopilot Switch, Stage Presets (Early/Mid/Endgame), Live Telemetry & Config Save/Load
]]

local Utils = require(script.Parent.Parent.core.Utils)

local Dashboard = {}
Dashboard.__index = Dashboard

function Dashboard.new(orchestrator, economyModule)
	return setmetatable({
		orch = orchestrator,
		economy = economyModule,
		toastText = "พร้อมทำงาน — เลือก Preset หรือเปิด Full Autopilot ได้เลย",
		connections = {},
	}, Dashboard)
end

function Dashboard:isEnabled()
	return self.orch.autopilotEnabled == true
end

function Dashboard:mountTab(page, palette, onStateChanged)
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 86),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local topLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Planet: - · Cleared: 0/61 · Rank 0",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local midLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 24),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.Gotham,
		Text = "Power: 0 · Ore: 0 · Shards: 0 · Candy: 0",
		TextSize = 11,
		TextColor3 = palette.TextMain,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local techLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 42),
		Size = UDim2.new(1, -20, 0, 15),
		Font = Enum.Font.Gotham,
		Text = "Reactor Lv.1 · Ship Lv.1 · Active Lock: Idle",
		TextSize = 10,
		TextColor3 = palette.TextSub,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local toastLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 61),
		Size = UDim2.new(1, -20, 0, 18),
		Font = Enum.Font.GothamBold,
		Text = self.toastText,
		TextSize = 11,
		TextColor3 = palette.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local autoBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 40),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, autoBtn)
	local autoStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.4 }, autoBtn)

	make("TextLabel", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		Text = "Stage Presets (เลือกโปรไฟล์ตามช่วงเกม — กดสลับได้ทันที)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, page)

	local presetRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, presetRow)

	local presetBtns = {}
	local presets = {
		{ id = "Early", label = "🌱 Early (G1-2)" },
		{ id = "Mid", label = "🚀 Mid (G3-7)" },
		{ id = "Endgame", label = "👑 Endgame (G8+)" },
	}
	for idx, p in ipairs(presets) do
		local b = make("TextButton", {
			LayoutOrder = idx,
			Size = UDim2.new(1 / 3, -4, 1, 0),
			BackgroundColor3 = palette.BtnAlt,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			Text = p.label,
			TextSize = 11,
			TextColor3 = palette.TextMain,
		}, presetRow)
		make("UICorner", { CornerRadius = UDim.new(0, 7) }, b)
		presetBtns[p.id] = b
		table.insert(self.connections, b.Activated:Connect(function()
			self.orch:applyPreset(p.id)
			self.orch.autopilotEnabled = true
			self.toastText = "เปิดใช้ Preset: " .. p.label .. " เรียบร้อย!"
			onStateChanged()
		end))
	end

	local qolRow = make("Frame", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, qolRow)

	local afkBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.30, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, qolRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, afkBtn)

	local stoneBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.32, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, qolRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, stoneBtn)

	local stratBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.38, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, qolRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, stratBtn)

	local actRow = make("Frame", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, actRow)

	local codesBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.44, -4, 1, 0),
		BackgroundColor3 = palette.Purple,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "🎁 Redeem All Codes",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, codesBtn)

	local saveBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.28, -4, 1, 0),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "💾 Save",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, saveBtn)

	local loadBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.28, -4, 1, 0),
		BackgroundColor3 = palette.BtnAlt,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "📂 Load",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, actRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, loadBtn)

	make("TextLabel", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "ลำดับคิว Orchestrator: Raid (:00) > Candy (:15) > Collect Roll > ตีดาว/ปลดกาแล็กซี > ซ้อมหมัด (ไม่แย่งเดินกัน)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, autoBtn.Activated:Connect(function()
		self.orch:setAutopilot(not self.orch.autopilotEnabled)
		if self.orch.autopilotEnabled then
			self.toastText = "Full Autopilot เปิดแล้ว (Preset: " .. self.orch.activePreset .. ")"
		else
			self.toastText = "ปิด Full Autopilot ทั้งหมดแล้ว"
		end
		onStateChanged()
	end))

	table.insert(self.connections, afkBtn.Activated:Connect(function()
		self.orch.antiAfkEnabled = not self.orch.antiAfkEnabled
		onStateChanged()
	end))

	table.insert(self.connections, stoneBtn.Activated:Connect(function()
		self.orch.dynamicStoneSwap = not self.orch.dynamicStoneSwap
		onStateChanged()
	end))

	table.insert(self.connections, stratBtn.Activated:Connect(function()
		local order = { "Smart", "PlanetFirst", "TrainFirst" }
		local idx = table.find(order, self.orch.farmStrategy or "Smart") or 1
		local nextStrat = order[(idx % #order) + 1]
		self.orch.farmStrategy = nextStrat
		self.toastText = "เปลี่ยนกลยุทธ์ฟาร์มเป็น: " .. nextStrat
		onStateChanged()
	end))

	table.insert(self.connections, codesBtn.Activated:Connect(function()
		task.spawn(function()
			if self.economy and self.economy.redeemAllCodes then
				self.toastText = "กำลังใส่โค้ดทั้งหมด..."
				onStateChanged()
				local count = self.economy:redeemAllCodes()
				self.toastText = string.format("ลองใส่โค้ดครบแล้ว (สำเร็จ %d โค้ด)", count)
				onStateChanged()
			end
		end)
	end))

	table.insert(self.connections, saveBtn.Activated:Connect(function()
		local ok = Utils.saveConfig(self.orch:exportConfig())
		self.toastText = ok and "บันทึก Config ลงไฟล์สำเร็จ ✓" or "Executor ไม่รองรับ writefile"
		onStateChanged()
	end))

	table.insert(self.connections, loadBtn.Activated:Connect(function()
		local loaded = Utils.loadConfig()
		if loaded and self.orch:importConfig(loaded) then
			self.toastText = "โหลด Config จากไฟล์สำเร็จ ✓"
		else
			self.toastText = "ไม่พบไฟล์ Config ที่บันทึกไว้"
		end
		onStateChanged()
	end))

	return function()
		local cleared, total = self.orch:getPlanetProgress()
		local curPid = self.orch:getCurrentPlanetId() or "-"
		local wId, hasM, curM, capM = self.orch:getEquippedMasteryInfo()
		local mTxt = hasM and string.format("%s M%d/%d", wId, curM, capM) or wId
		topLbl.Text = string.format("Planet: %s (%d/%d) · Rank %d · %s", curPid, cleared, total, self.orch:getRank(), mTxt)
		midLbl.Text = string.format(
			"Pwr: %s · Ore: %s · Shards: %s · Candy: %s",
			Utils.fmtNum(self.orch:getPower()),
			Utils.fmtNum(self.orch:getOre()),
			Utils.fmtNum(self.orch:getShards()),
			Utils.fmtNum(self.orch:getCandy())
		)
		local snap = self.orch:getGoalSnapshot()
		techLbl.Text = string.format(
			"Reactor Lv.%d/9 · Ship Lv.%d/5 · Goal: %s",
			self.orch:getReactorLevel(),
			self.orch:getShipLevel(),
			snap.activeLabel
		)
		toastLbl.Text = self.toastText

		if self.orch.autopilotEnabled then
			autoBtn.BackgroundColor3 = palette.On
			autoStroke.Color = palette.OnBright
			autoBtn.Text = "● 🤖 Full Autopilot: กำลังทำงาน (" .. self.orch.activePreset .. ")"
		else
			autoBtn.BackgroundColor3 = palette.Off
			autoStroke.Color = palette.OffBright
			autoBtn.Text = "○ 🤖 Full Autopilot: ปิดอยู่ (กดเพื่อเปิดครบวงจร)"
		end

		for id, b in pairs(presetBtns) do
			b.BackgroundColor3 = (self.orch.activePreset == id) and palette.AccentDim or palette.BtnAlt
		end

		afkBtn.BackgroundColor3 = self.orch.antiAfkEnabled and palette.AccentDim or palette.BtnAlt
		afkBtn.Text = self.orch.antiAfkEnabled and "AFK: เปิด" or "AFK: ปิด"

		stoneBtn.BackgroundColor3 = self.orch.dynamicStoneSwap and palette.AccentDim or palette.BtnAlt
		stoneBtn.Text = self.orch.dynamicStoneSwap and "Stone: เปิด" or "Stone: ปิด"

		local strat = self.orch.farmStrategy or "Smart"
		if strat == "PlanetFirst" then
			stratBtn.BackgroundColor3 = palette.On
			stratBtn.Text = "🪐 Planet First"
		elseif strat == "TrainFirst" then
			stratBtn.BackgroundColor3 = palette.Warn
			stratBtn.Text = "🥊 Train First"
		else
			stratBtn.BackgroundColor3 = palette.AccentDim
			stratBtn.Text = "⚖️ Smart Break-Even"
		end
	end
end

function Dashboard:destroy()
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
end

return Dashboard
