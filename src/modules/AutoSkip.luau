--[[
	AutoSkip Module v3.2 — Skip Everything Skippable in Destroy Planets for Powers
	- TravelCutscene instant skip (PlayerGui.TravelCutscene Skip button + TravelCutscene.Cancel())
	- ObtainCutscene instant skip (PlayerGui.ObtainCutscene Skip button when rolling weapons)
	- RollScreen popup & RollDim lighting cleanup
	- UnlockPopup / UpdateNotice / FavoritePrompt / NotifyPrompt auto-dismiss
	- FastMode / Performance Settings via Remotes.SettingAction (FastMode=true, MoveVfx/ScreenShake/ImpactFrames/RaidAlerts=false)
	- Auto TraitSkip list via Remotes.TraitAction("Skip", id, true) for low-band traits
]]

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local AutoSkip = {}
AutoSkip.__index = AutoSkip

local DEFAULT_CONFIG = {
	ENABLED = true,
	SKIP_CUTSCENES = true,
	SKIP_POPUPS = true,
	SKIP_ROLL_SCREEN = true,
	FAST_MODE = true,
	AUTO_TRAIT_SKIP = true,
}

local FAST_SETTINGS = {
	{ id = "FastMode", value = true },
	{ id = "MoveVfx", value = false },
	{ id = "ScreenShake", value = false },
	{ id = "ImpactFrames", value = false },
	{ id = "RaidAlerts", value = false },
}

local DISMISS_GUIS = {
	UnlockPopup = true,
	UpdateNotice = true,
	FavoritePrompt = true,
	NotifyPrompt = true,
}

function AutoSkip.new(orchestrator, overrides)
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
		skippedCount = 0,
		fastApplied = false,
		traitSkipApplied = false,
		statusText = "พร้อมทำงาน (เปิดอัตโนมัติ)",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoSkip)
end

function AutoSkip:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoSkip:applyFastSettings()
	local settingAction = Utils.getRemote("SettingAction")
	if not settingAction then
		return false
	end
	local applied = 0
	for _, s in ipairs(FAST_SETTINGS) do
		local cur = LocalPlayer:GetAttribute("Setting_" .. s.id)
		if cur ~= s.value then
			pcall(function()
				settingAction:FireServer(s.id, s.value, true)
			end)
			applied = applied + 1
		end
	end
	self.fastApplied = true
	if applied > 0 then
		self:setStatus("เปิด FastMode + ปิด VFX/Shake/Alerts แล้ว ✓")
	end
	return true
end

function AutoSkip:applyTraitSkipList(stopBand)
	local traitAction = Utils.getRemote("TraitAction")
	local tc = Utils.getShared("TraitConfig")
	if not traitAction or not tc or type(tc.List) ~= "table" then
		return 0
	end
	local minKeepBand = tonumber(stopBand) or 4
	local currentSkips = {}
	if tc.Skips then
		local ok, sk = pcall(tc.Skips, LocalPlayer)
		if ok and type(sk) == "table" then
			currentSkips = sk
		end
	end
	local changed = 0
	for _, entry in ipairs(tc.List) do
		if type(entry) == "table" and type(entry.Id) == "string" and type(entry.Band) == "number" then
			local shouldSkip = entry.Band < minKeepBand
			local isSkipped = currentSkips[entry.Id] == true
			if shouldSkip ~= isSkipped then
				pcall(function()
					traitAction:InvokeServer("Skip", entry.Id, shouldSkip)
				end)
				changed = changed + 1
				task.wait(0.05)
			end
		end
	end
	self.traitSkipApplied = true
	return changed
end

function AutoSkip:trySkipCutsceneGui(gui)
	if not gui or not gui.Parent then
		return false
	end
	local skipBtn = gui:FindFirstChild("Skip", true)
	if skipBtn and skipBtn:IsA("GuiButton") and skipBtn.Visible then
		if Utils.clickGuiButton(skipBtn) then
			self.skippedCount = self.skippedCount + 1
			self:setStatus(string.format("Skip %s แล้ว (%d ครั้ง)", gui.Name, self.skippedCount))
			return true
		end
	end
	return false
end

function AutoSkip:tryDismissPopup(gui)
	if not gui or not gui.Parent then
		return false
	end
	if gui:IsA("ScreenGui") and not gui.Enabled then
		return false
	end
	-- Try clicking Skip / Close / Dismiss / OK buttons first cleanly
	for _, desc in ipairs(gui:GetDescendants()) do
		if desc:IsA("GuiButton") and desc.Visible then
			local n = string.lower(desc.Name)
			local t = desc:IsA("TextButton") and string.lower(desc.Text or "") or ""
			if n == "skip" or n == "close" or n == "dismiss" or t == "skip" or t == "x" or t == "close" or t == "ok" or t == "no thanks" then
				Utils.clickGuiButton(desc)
				self.skippedCount = self.skippedCount + 1
				return true
			end
		end
	end
	return false
end

function AutoSkip:stepLoop()
	if not self.config.ENABLED then
		task.wait(0.5)
		return
	end

	-- 1. Enforce FastMode + no VFX/Shake once Remotes are loaded
	if self.config.FAST_MODE and not self.fastApplied then
		self:applyFastSettings()
	end

	-- 2. Auto-Skip TravelCutscene & ObtainCutscene
	if self.config.SKIP_CUTSCENES then
		local travelGui = PlayerGui:FindFirstChild("TravelCutscene")
		if travelGui then
			self:trySkipCutsceneGui(travelGui)
		end
		local travelMod = Utils.getShared("TravelCutscene")
		if travelMod and travelMod.Playing == true and travelMod.Cancel then
			local tGui = PlayerGui:FindFirstChild("TravelCutscene")
			if tGui then
				self:trySkipCutsceneGui(tGui)
			end
		end

		local obtainGui = PlayerGui:FindFirstChild("ObtainCutscene")
		if obtainGui then
			self:trySkipCutsceneGui(obtainGui)
		end
	end

	-- 3. Auto-Hide RollScreen popup & RollDim blur/color effect
	if self.config.SKIP_ROLL_SCREEN then
		local rollGui = PlayerGui:FindFirstChild("RollScreen")
		if rollGui and rollGui:IsA("ScreenGui") and rollGui.Enabled then
			rollGui.Enabled = false
			self.skippedCount = self.skippedCount + 1
		end
		local rollDim = Lighting:FindFirstChild("RollDim")
		if rollDim and rollDim:IsA("ColorCorrectionEffect") and rollDim.Enabled then
			rollDim.Enabled = false
		end
	end

	-- 4. Auto-dismiss blocking popups (UnlockPopup, UpdateNotice, FavoritePrompt, NotifyPrompt)
	if self.config.SKIP_POPUPS then
		for guiName, _ in pairs(DISMISS_GUIS) do
			local g = PlayerGui:FindFirstChild(guiName)
			if g then
				self:tryDismissPopup(g)
			end
		end
	end

	-- 5. Sync native TraitSkip list once
	if self.config.AUTO_TRAIT_SKIP and not self.traitSkipApplied then
		local rollMod = self.orch.modules["roll"]
		local stopBand = (rollMod and rollMod.config and rollMod.config.TRAIT_STOP_BAND) or 4
		task.spawn(function()
			self:applyTraitSkipList(stopBand)
		end)
		self.traitSkipApplied = true
	end

	task.wait(0.18)
end

function AutoSkip:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState then
		self:setStatus("ปิดอยู่")
	else
		self.fastApplied = false
		self:setStatus("กำลัง Skip คัตซีน/ป๊อปอัปอัตโนมัติ ✓")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoSkip:isEnabled()
	return self.config.ENABLED
end

function AutoSkip:mountTab(page, palette, onStateChanged)
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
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
		Text = "Skipped: 0 · FastMode: -",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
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
	local cutBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, cutBtn)
	local popBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, popBtn)

	local r2 = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r2)
	local rollScrBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, rollScrBtn)
	local fastBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, fastBtn)

	local applyBtn = make("TextButton", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = palette.Purple,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "⚡ กดตั้งค่า FastMode + TraitSkip ทั้งหมดตอนนี้",
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, applyBtn)

	make("TextLabel", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "ข้ามอัตโนมัติ: คัตซีนวาร์ปดาว (TravelCutscene), คัตซีนสุ่มอาวุธ (ObtainCutscene), หน้า RollScreen, ป๊อปอัปปลดล็อก/เตือน, และตั้ง FastMode + TraitSkip",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, cutBtn.Activated:Connect(function()
		self.config.SKIP_CUTSCENES = not self.config.SKIP_CUTSCENES
		onStateChanged()
	end))
	table.insert(self.connections, popBtn.Activated:Connect(function()
		self.config.SKIP_POPUPS = not self.config.SKIP_POPUPS
		onStateChanged()
	end))
	table.insert(self.connections, rollScrBtn.Activated:Connect(function()
		self.config.SKIP_ROLL_SCREEN = not self.config.SKIP_ROLL_SCREEN
		onStateChanged()
	end))
	table.insert(self.connections, fastBtn.Activated:Connect(function()
		self.config.FAST_MODE = not self.config.FAST_MODE
		if self.config.FAST_MODE then
			self:applyFastSettings()
		end
		onStateChanged()
	end))
	table.insert(self.connections, applyBtn.Activated:Connect(function()
		task.spawn(function()
			self:applyFastSettings()
			local rollMod = self.orch.modules["roll"]
			local stopBand = (rollMod and rollMod.config and rollMod.config.TRAIT_STOP_BAND) or 4
			local n = self:applyTraitSkipList(stopBand)
			self:setStatus(string.format("ตั้ง FastMode + TraitSkip (%d รายการ) สำเร็จ ✓", n))
		end)
	end))

	return function()
		local fm = LocalPlayer:GetAttribute("Setting_FastMode") == true
		metaLbl.Text = string.format("Skipped: %d ครั้ง · FastMode: %s", self.skippedCount, fm and "ON" or "OFF")
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Skip (ข้ามทุกอย่าง): เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Skip (ข้ามทุกอย่าง): ปิดอยู่"
		end

		cutBtn.BackgroundColor3 = self.config.SKIP_CUTSCENES and palette.AccentDim or palette.BtnAlt
		cutBtn.Text = self.config.SKIP_CUTSCENES and "Skip คัตซีนวาร์ป/สุ่ม: เปิด" or "Skip คัตซีน: ปิด"

		popBtn.BackgroundColor3 = self.config.SKIP_POPUPS and palette.AccentDim or palette.BtnAlt
		popBtn.Text = self.config.SKIP_POPUPS and "ปิด Popup อัตโนมัติ: เปิด" or "ปิด Popup: ปิด"

		rollScrBtn.BackgroundColor3 = self.config.SKIP_ROLL_SCREEN and palette.AccentDim or palette.BtnAlt
		rollScrBtn.Text = self.config.SKIP_ROLL_SCREEN and "ซ่อนหน้า RollScreen: เปิด" or "หน้า RollScreen: ปิด"

		fastBtn.BackgroundColor3 = self.config.FAST_MODE and palette.AccentDim or palette.BtnAlt
		fastBtn.Text = self.config.FAST_MODE and "FastMode + ปิด VFX: เปิด" or "FastMode: ปิด"
	end
end

function AutoSkip:start()
	if self.running then
		return
	end
	self.running = true

	-- Event-driven instant skip on cutscene GUI creation
	table.insert(self.connections, PlayerGui.ChildAdded:Connect(function(child)
		if not self.running or not self.config.ENABLED then
			return
		end
		if self.config.SKIP_CUTSCENES and (child.Name == "TravelCutscene" or child.Name == "ObtainCutscene") then
			task.delay(0.08, function()
				self:trySkipCutsceneGui(child)
			end)
		elseif self.config.SKIP_ROLL_SCREEN and child.Name == "RollScreen" and child:IsA("ScreenGui") then
			child.Enabled = false
		elseif self.config.SKIP_POPUPS and DISMISS_GUIS[child.Name] then
			task.delay(0.1, function()
				self:tryDismissPopup(child)
			end)
		end
	end))

	self.loopThread = task.spawn(function()
		while self.running do
			local ok, err = pcall(function()
				self:stepLoop()
			end)
			if not ok then
				warn("[AutoSkip] " .. tostring(err))
				task.wait(1)
			end
		end
	end)
end

function AutoSkip:destroy()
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

return AutoSkip
