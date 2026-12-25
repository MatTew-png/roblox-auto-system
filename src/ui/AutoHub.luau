--!strict
--[[
	AutoHub UI v3.0 — Full-Loop Tabbed Command Center
	- Live Raid (:00) & Candy Crash (:15) countdown ticker right inside the header
	- Scrollable horizontal tab bar supporting 7+ modules cleanly
	- Draggable window + Top-Right Toggle Pill + F6 Hotkey + Game Settings Header shortcut
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local AutoHub = {}
AutoHub.__index = AutoHub

local PALETTE = {
	Bg = Color3.fromRGB(14, 18, 30),
	Panel = Color3.fromRGB(20, 25, 42),
	Card = Color3.fromRGB(28, 35, 56),
	BtnAlt = Color3.fromRGB(39, 48, 76),
	Stroke = Color3.fromRGB(68, 84, 124),
	TextMain = Color3.fromRGB(244, 247, 255),
	TextSub = Color3.fromRGB(160, 174, 210),
	Accent = Color3.fromRGB(56, 189, 248),
	AccentDim = Color3.fromRGB(28, 92, 142),
	On = Color3.fromRGB(30, 152, 88),
	OnBright = Color3.fromRGB(74, 222, 128),
	Off = Color3.fromRGB(142, 44, 54),
	OffBright = Color3.fromRGB(239, 98, 110),
	Gold = Color3.fromRGB(250, 204, 21),
	Warn = Color3.fromRGB(248, 160, 112),
	Purple = Color3.fromRGB(168, 85, 247),
	Pink = Color3.fromRGB(244, 114, 182),
}

export type TabDef = {
	id: string,
	label: string,
	isActive: () -> boolean,
	mount: (page: ScrollingFrame, palette: any, onStateChanged: () -> ()) -> () -> (),
}

function AutoHub.new(opts: { guiName: string?, title: string?, toggleKey: Enum.KeyCode?, orchestrator: any? }?)
	local make = Utils.make
	local guiName = (opts and opts.guiName) or "RobloxAutoHubGui"
	local title = (opts and opts.title) or "Auto Hub v3.0"
	local toggleKey = if opts and opts.toggleKey ~= nil then opts.toggleKey else Enum.KeyCode.F6
	local orchestrator = opts and opts.orchestrator

	local old = PlayerGui:FindFirstChild(guiName)
	if old then
		old:Destroy()
	end

	local gui = make("ScreenGui", {
		Name = guiName,
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 100,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, PlayerGui) :: ScreenGui

	-- Top-right quick toggle pill (left of game's Settings gear)
	local openBtn = make("TextButton", {
		Name = "ToggleHubBtn",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -86, 0, 12),
		Size = UDim2.fromOffset(128, 34),
		BackgroundColor3 = PALETTE.Panel,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		Text = "⚡ Auto Hub v3",
		TextSize = 12,
		TextColor3 = PALETTE.TextMain,
	}, gui) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(0, 10) }, openBtn)
	make("UIStroke", { Color = PALETTE.Accent, Thickness = 1.4 }, openBtn)

	local badge = make("TextLabel", {
		Name = "Badge",
		Visible = false,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 4, 0, -6),
		Size = UDim2.fromOffset(44, 16),
		BackgroundColor3 = PALETTE.On,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "0 ON",
		TextSize = 9,
		TextColor3 = PALETTE.TextMain,
		ZIndex = 5,
	}, openBtn) :: TextLabel
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)

	-- Main modal container (460x420)
	local panel = make("Frame", {
		Name = "HubPanel",
		Visible = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(460, 420),
		BackgroundColor3 = PALETTE.Panel,
		BorderSizePixel = 0,
	}, gui) :: Frame
	make("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
	make("UIStroke", { Color = PALETTE.Stroke, Thickness = 1.6 }, panel)

	-- Draggable Header
	local header = make("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundColor3 = PALETTE.Bg,
		BorderSizePixel = 0,
	}, panel) :: Frame
	make("UICorner", { CornerRadius = UDim.new(0, 14) }, header)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(0, 175, 1, 0),
		Font = Enum.Font.GothamBold,
		Text = "⚡ " .. title,
		TextSize = 14,
		TextColor3 = PALETTE.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, header)

	-- Live Event Countdown Pill inside header
	local tickerLbl = make("TextLabel", {
		Name = "EventTicker",
		BackgroundColor3 = PALETTE.Card,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -44, 0.5, 0),
		Size = UDim2.fromOffset(210, 24),
		Font = Enum.Font.GothamBold,
		Text = "Raid --:-- · Candy --:--",
		TextSize = 10,
		TextColor3 = PALETTE.Gold,
	}, header) :: TextLabel
	make("UICorner", { CornerRadius = UDim.new(0, 7) }, tickerLbl)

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
	}, header) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, closeBtn)

	-- Horizontal scrollable tab bar
	local tabBar = make("ScrollingFrame", {
		Name = "TabBar",
		Position = UDim2.fromOffset(10, 48),
		Size = UDim2.new(1, -20, 0, 32),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 2,
		ScrollingDirection = Enum.ScrollingDirection.X,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
	}, panel) :: ScrollingFrame
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	}, tabBar)

	local body = make("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(10, 86),
		Size = UDim2.new(1, -20, 1, -96),
		BackgroundTransparency = 1,
	}, panel) :: Frame

	local self = setmetatable({
		gui = gui,
		panel = panel,
		openBtn = openBtn,
		closeBtn = closeBtn,
		badge = badge,
		tickerLbl = tickerLbl,
		tabBar = tabBar,
		body = body,
		toggleKey = toggleKey,
		orchestrator = orchestrator,
		activeTab = "",
		tabs = {} :: { TabDef },
		tabButtons = {} :: { [string]: TextButton },
		pages = {} :: { [string]: ScrollingFrame },
		refreshers = {} :: { () -> () },
		connections = {} :: { RBXScriptConnection },
		settingsBtn = nil :: TextButton?,
		tickerThread = nil :: thread?,
		running = true,
	}, AutoHub)

	-- Drag support on header
	local dragging = false
	local dragStart = Vector2.zero
	local startPos = panel.Position
	table.insert(self.connections, header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = panel.Position
		end
	end))
	table.insert(self.connections, UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			panel.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))
	table.insert(self.connections, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))

	-- Settings header shortcut button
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
			Size = UDim2.fromOffset(195, 54),
			BackgroundColor3 = PALETTE.AccentDim,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			Text = "⚡ Auto Hub v3",
			TextSize = 24,
			TextColor3 = PALETTE.TextMain,
			ZIndex = 9,
		}, sHeader) :: TextButton
		make("UICorner", { CornerRadius = UDim.new(0, 10) }, btn)
		make("UIStroke", { Color = PALETTE.Accent, Thickness = 2 }, btn)
		self.settingsBtn = btn
		table.insert(self.connections, btn.Activated:Connect(function()
			local ps = LocalPlayer:FindFirstChild("PlayerScripts")
			local toggleSettings = ps and ps:FindFirstChild("ToggleSettings")
			if toggleSettings and toggleSettings:IsA("BindableEvent") then
				toggleSettings:Fire()
			elseif settingsGui and settingsGui:IsA("ScreenGui") then
				settingsGui.Enabled = false
			end
			self:setOpen(true)
		end))
	end
	mountSettingsHeaderBtn()
	table.insert(self.connections, PlayerGui.ChildAdded:Connect(function(child)
		if child.Name == "Settings" then
			task.delay(0.2, mountSettingsHeaderBtn)
		end
	end))

	table.insert(self.connections, openBtn.Activated:Connect(function()
		self:setOpen(not self.panel.Visible)
	end))
	table.insert(self.connections, closeBtn.Activated:Connect(function()
		self:setOpen(false)
	end))
	if toggleKey then
		table.insert(self.connections, UserInputService.InputBegan:Connect(function(input, gp)
			if gp or UserInputService:GetFocusedTextBox() then
				return
			end
			if input.KeyCode == toggleKey then
				self:setOpen(not self.panel.Visible)
			end
		end))
	end

	-- 1-second live header countdown & periodic UI refresh
	self.tickerThread = task.spawn(function()
		while self.running do
			if self.orchestrator then
				local raidOn, raidSec = self.orchestrator:getRaidCountdown()
				local candyOn, candySec = self.orchestrator:getCandyCountdown()
				local rTxt = if raidOn then ("RAID NOW " .. Utils.fmtTime(raidSec)) else ("Raid " .. Utils.fmtTime(raidSec))
				local cTxt = if candyOn then ("CANDY " .. Utils.fmtTime(candySec)) else ("Candy " .. Utils.fmtTime(candySec))
				self.tickerLbl.Text = rTxt .. " · " .. cTxt
				self.tickerLbl.TextColor3 = if raidOn then PALETTE.OffBright elseif candyOn then PALETTE.Pink else PALETTE.Gold
			end
			if self.panel.Visible then
				self:refresh()
			end
			task.wait(1.0)
		end
	end)

	return self
end

function AutoHub:setOpen(isOpen: boolean)
	self.panel.Visible = isOpen
	if isOpen then
		self:refresh()
	end
end

function AutoHub:selectTab(tabId: string)
	self.activeTab = tabId
	for id, page in pairs(self.pages) do
		page.Visible = (id == tabId)
	end
	for id, btn in pairs(self.tabButtons) do
		local isSel = (id == tabId)
		btn.BackgroundColor3 = if isSel then PALETTE.AccentDim else PALETTE.Card
		btn.TextColor3 = if isSel then PALETTE.TextMain else PALETTE.TextSub
	end
end

function AutoHub:refresh()
	for _, fn in ipairs(self.refreshers) do
		pcall(fn)
	end
	local count = 0
	for _, tab in ipairs(self.tabs) do
		if tab.isActive() then
			count += 1
		end
	end
	self.badge.Visible = count > 0
	self.badge.Text = tostring(count) .. " ON"
end

function AutoHub:addTab(def: TabDef)
	local make = Utils.make
	table.insert(self.tabs, def)
	local tabCount = #self.tabs

	local btn = make("TextButton", {
		LayoutOrder = tabCount,
		Size = UDim2.fromOffset(74, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = PALETTE.Card,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		Text = " " .. def.label .. " ",
		TextSize = 11,
		TextColor3 = PALETTE.TextSub,
	}, self.tabBar) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, btn)
	make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, btn)
	self.tabButtons[def.id] = btn

	local page = make("ScrollingFrame", {
		Name = "Page_" .. def.id,
		Visible = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, self.body) :: ScrollingFrame
	make("UIListLayout", {
		Padding = UDim.new(0, 7),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, page)
	make("UIPadding", { PaddingRight = UDim.new(0, 4), PaddingBottom = UDim.new(0, 6) }, page)
	self.pages[def.id] = page

	local refresher = def.mount(page, PALETTE, function()
		self:refresh()
	end)
	table.insert(self.refreshers, refresher)

	table.insert(self.connections, btn.Activated:Connect(function()
		self:selectTab(def.id)
		self:refresh()
	end))

	if tabCount == 1 then
		self:selectTab(def.id)
	end
	self:refresh()
end

function AutoHub:destroy()
	self.running = false
	if self.tickerThread then
		pcall(task.cancel, self.tickerThread)
		self.tickerThread = nil
	end
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.settingsBtn and self.settingsBtn.Parent then
		self.settingsBtn:Destroy()
		self.settingsBtn = nil
	end
	if self.gui and self.gui.Parent then
		self.gui:Destroy()
	end
end

return AutoHub
