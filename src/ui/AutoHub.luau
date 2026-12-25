--!strict
--[[
	AutoHub UI — Pluggable Tabbed Modal + Top-Right Toggle Pill + F6 Hotkey
	Designed for Destroy Planets for Powers (Auto Train / Auto Roll / Auto Rank Up)
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local AutoHub = {}
AutoHub.__index = AutoHub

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

export type TabDef = {
	id: string,
	label: string,
	isActive: () -> boolean,
	mount: (page: Frame, palette: any, onStateChanged: () -> ()) -> () -> (),
}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		(obj :: any)[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

function AutoHub.new(opts: { guiName: string?, title: string?, toggleKey: Enum.KeyCode? }?)
	local guiName = (opts and opts.guiName) or "RobloxAutoHubGui"
	local title = (opts and opts.title) or "Auto Hub v2.0"
	local toggleKey = if opts and opts.toggleKey ~= nil then opts.toggleKey else Enum.KeyCode.F6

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
	}, gui) :: TextButton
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
	}, openBtn) :: TextLabel
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)

	local panel = make("Frame", {
		Name = "HubPanel",
		Visible = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(370, 320),
		BackgroundColor3 = PALETTE.Panel,
		BorderSizePixel = 0,
	}, gui) :: Frame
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
		Text = "⚡ " .. title,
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
	}, header) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, closeBtn)

	local tabBar = make("Frame", {
		Position = UDim2.fromOffset(12, 48),
		Size = UDim2.new(1, -24, 0, 30),
		BackgroundTransparency = 1,
	}, panel) :: Frame
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, tabBar)

	local body = make("Frame", {
		Position = UDim2.fromOffset(12, 86),
		Size = UDim2.new(1, -24, 1, -98),
		BackgroundTransparency = 1,
	}, panel) :: Frame

	local self = setmetatable({
		gui = gui,
		panel = panel,
		openBtn = openBtn,
		closeBtn = closeBtn,
		badge = badge,
		tabBar = tabBar,
		body = body,
		toggleKey = toggleKey,
		activeTab = "",
		tabs = {} :: { TabDef },
		tabButtons = {} :: { [string]: TextButton },
		pages = {} :: { [string]: Frame },
		refreshers = {} :: { () -> () },
		connections = {} :: { RBXScriptConnection },
		settingsBtn = nil :: TextButton?,
	}, AutoHub)

	-- Mount an "⚡ Auto Hub" shortcut right inside the game's Settings header (left of the red X button)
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
		fn()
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
	table.insert(self.tabs, def)
	local tabCount = #self.tabs

	local btn = make("TextButton", {
		LayoutOrder = tabCount,
		Size = UDim2.new(1 / math.max(1, tabCount), -4, 1, 0),
		BackgroundColor3 = PALETTE.Card,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		Text = def.label,
		TextSize = 12,
		TextColor3 = PALETTE.TextSub,
	}, self.tabBar) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, btn)
	self.tabButtons[def.id] = btn

	-- Rebalance widths across all tab buttons
	for _, b in pairs(self.tabButtons) do
		b.Size = UDim2.new(1 / tabCount, -4, 1, 0)
	end

	local page = make("Frame", {
		Name = "Page_" .. def.id,
		Visible = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, self.body) :: Frame
	make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, page)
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
