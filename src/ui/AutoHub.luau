--[[
	AutoHub UI v4.0 (Stud-UI Edition) — Executor-Safe Toy-Brick Command Center
	- Full Stud-UI aesthetic: slate chassis, thick ink borders, studded colored header bar,
	  square white-bordered red Close button, 3D bevelled toy-brick tabs/cards/buttons,
	  black-outlined bold text, pop-in open animation, and live 6-theme switcher!
	- Themes: Stud, Space, Lava, Candy, Frost, Royal (persisted via Orchestrator config)
	- Pure Lua 5.1 / Luau (zero type annotations, zero `::` casts, zero local-only textures)
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Utils = require(script.Parent.Parent.core.Utils)
local StudKit = require(script.Parent.StudKit)

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local AutoHub = {}
AutoHub.__index = AutoHub

function AutoHub.new(opts)
	local make = Utils.make
	local guiName = (opts and opts.guiName) or "RobloxAutoHubGui"
	local title = (opts and opts.title) or "AUTO HUB v4.0"
	local toggleKey = (opts and opts.toggleKey ~= nil) and opts.toggleKey or Enum.KeyCode.F6
	local orchestrator = opts and opts.orchestrator
	local initialThemeName = (opts and opts.theme) or (orchestrator and orchestrator.uiTheme) or "Stud"
	local themeIdx = StudKit.getThemeIndex(initialThemeName)
	local theme = StudKit.THEMES[themeIdx]

	local palette = StudKit.syncPalette({}, theme)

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
	}, PlayerGui)

	-- Floating Top-Right Stud-UI Toy-Brick Toggle Tile
	local openBtn = make("TextButton", {
		Name = "ToggleHubBtn",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -86, 0, 12),
		Size = UDim2.fromOffset(138, 38),
		BackgroundColor3 = theme.bar,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "⚡ Auto Hub v4",
		TextSize = 13,
		TextColor3 = theme.textMain,
		ZIndex = 4,
	}, gui)
	StudKit.upgradeButton(openBtn, theme, {
		lip = 4,
		corner = theme.btnCorner,
		stroke = 3,
		studs = true,
		studCols = 6,
		studRows = 2,
	})

	local badge = make("TextLabel", {
		Name = "Badge",
		Visible = false,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 6, 0, -7),
		Size = UDim2.fromOffset(48, 18),
		BackgroundColor3 = theme.on,
		BorderSizePixel = 0,
		Text = "0 ON",
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = 12,
	}, openBtn)
	StudKit.ensureCorner(badge, 9)
	StudKit.ensureStroke(badge, 2, theme.ink, 0, true)
	StudKit.applyFont(badge, "bold")
	local badgeScale = make("UIScale", { Scale = 1 }, badge)

	-- Outer Holder for Pop-In Motion & Drop Shadow
	local holder = make("Frame", {
		Name = "HubHolder",
		Visible = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(496, 456),
		BackgroundTransparency = 1,
		ZIndex = 5,
	}, gui)
	local holderScale = make("UIScale", { Name = "Motion", Scale = 0.78 }, holder)

	local shadow = make("Frame", {
		Name = "Shadow",
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.52,
		BorderSizePixel = 0,
		ZIndex = 4,
	}, holder)
	StudKit.ensureCorner(shadow, theme.corner)

	-- Main Slate Toy-Brick Chassis
	local panel = make("Frame", {
		Name = "HubPanel",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = theme.panel,
		BorderSizePixel = 0,
		ZIndex = 6,
	}, holder)
	StudKit.ensureCorner(panel, theme.corner)
	StudKit.ensureStroke(panel, theme.panelStroke, theme.ink, 0, true)

	-- Full-Width Studded Colored Header Bar
	local header = make("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, 50),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 12,
	}, panel)
	StudKit.ensureCorner(header, theme.corner)
	local headerGrad = make("UIGradient", { Rotation = 90 }, header)

	-- Square off bottom corners of header bar seamlessly
	local headerBotSq = make("Frame", {
		Name = "BarBottomSq",
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundColor3 = StudKit.darken(theme.bar, 0.14),
		BorderSizePixel = 0,
		ZIndex = 11,
	}, panel)

	local headerLine = make("Frame", {
		Name = "HeaderInkLine",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 4),
		BackgroundColor3 = theme.ink,
		BorderSizePixel = 0,
		ZIndex = 15,
	}, header)

	local titleLbl = make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0, 160, 1, -2),
		Text = "⚡ " .. string.upper(title),
		TextSize = 17,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 16,
	}, header)
	StudKit.outlineText(titleLbl, theme, 2.6, "title")

	-- Chunky Dark Track Event Ticker Pill (Raid / Candy)
	local tickerWrap = make("Frame", {
		Name = "TickerPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -130, 0.5, -1),
		Size = UDim2.fromOffset(186, 28),
		BackgroundColor3 = theme.track,
		BorderSizePixel = 0,
		ZIndex = 16,
	}, header)
	StudKit.ensureCorner(tickerWrap, 7)
	StudKit.ensureStroke(tickerWrap, 2.4, theme.ink, 0, true)

	local tickerLbl = make("TextLabel", {
		Name = "EventTicker",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "Raid --:-- · Snow --:--",
		TextSize = 11,
		TextColor3 = theme.gold,
		ZIndex = 17,
	}, tickerWrap)
	StudKit.outlineText(tickerLbl, theme, 1.5, "bold")

	-- Live Theme Cycle Stud Button (right inside header bar!)
	local themeBtn = make("TextButton", {
		Name = "ThemeBtn",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -48, 0.5, -1),
		Size = UDim2.fromOffset(76, 30),
		BackgroundColor3 = theme.tabOn,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = theme.icon .. " " .. theme.name,
		TextSize = 11,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = 16,
	}, header)
	StudKit.upgradeButton(themeBtn, theme, { lip = 3, corner = 6, stroke = 2.4 })

	-- Iconic Square Red Close Button (thick white edge + outer ink border + outlined X)
	local closeOuter = make("Frame", {
		Name = "CloseOuter",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, -1),
		Size = UDim2.fromOffset(34, 34),
		BackgroundColor3 = theme.ink,
		BorderSizePixel = 0,
		ZIndex = 16,
	}, header)
	StudKit.ensureCorner(closeOuter, 7)

	local closeBtn = make("TextButton", {
		Name = "CloseBtn",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -4, 1, -4),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 17,
	}, closeOuter)
	StudKit.ensureCorner(closeBtn, 6)
	local closeGrad = make("UIGradient", { Rotation = 90 }, closeBtn)
	local closeEdgeStroke = StudKit.ensureStroke(closeBtn, 2.4, theme.closeEdge, 0, true)
	local closeScale = make("UIScale", { Scale = 1 }, closeOuter)

	local closeXLbl = make("TextLabel", {
		Name = "X",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "X",
		TextSize = 18,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = 18,
	}, closeBtn)
	StudKit.outlineText(closeXLbl, theme, 2.2, "title")

	closeBtn.MouseEnter:Connect(function()
		StudKit.tween(closeScale, 0.1, { Scale = 1.08 })
	end)
	closeBtn.MouseLeave:Connect(function()
		StudKit.tween(closeScale, 0.1, { Scale = 1 })
	end)
	closeBtn.MouseButton1Down:Connect(function()
		StudKit.tween(closeScale, 0.06, { Scale = 0.90 })
	end)
	closeBtn.MouseButton1Up:Connect(function()
		StudKit.tween(closeScale, 0.1, { Scale = 1 })
	end)

	-- Chunky Stud Tab Bar
	local tabBar = make("ScrollingFrame", {
		Name = "TabBar",
		Position = UDim2.fromOffset(10, 56),
		Size = UDim2.new(1, -20, 0, 38),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 2,
		ScrollingDirection = Enum.ScrollingDirection.X,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ZIndex = 10,
	}, panel)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	}, tabBar)
	make("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 4) }, tabBar)

	-- Recessed Stud Body Well
	local bodyWell = make("Frame", {
		Name = "BodyWell",
		Position = UDim2.fromOffset(10, 99),
		Size = UDim2.new(1, -20, 1, -109),
		BackgroundColor3 = theme.well,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 8,
	}, panel)
	StudKit.ensureCorner(bodyWell, math.max(4, theme.corner - 1))
	StudKit.ensureStroke(bodyWell, 2.6, theme.ink, 0, true)

	local body = make("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 1, -14),
		BackgroundTransparency = 1,
		ZIndex = 10,
	}, bodyWell)

	local self = setmetatable({
		gui = gui,
		holder = holder,
		holderScale = holderScale,
		shadow = shadow,
		panel = panel,
		header = header,
		headerGrad = headerGrad,
		headerBotSq = headerBotSq,
		headerLine = headerLine,
		titleLbl = titleLbl,
		tickerWrap = tickerWrap,
		tickerLbl = tickerLbl,
		themeBtn = themeBtn,
		closeOuter = closeOuter,
		closeBtn = closeBtn,
		closeGrad = closeGrad,
		closeEdgeStroke = closeEdgeStroke,
		closeXLbl = closeXLbl,
		openBtn = openBtn,
		badge = badge,
		badgeScale = badgeScale,
		tabBar = tabBar,
		bodyWell = bodyWell,
		body = body,
		toggleKey = toggleKey,
		orchestrator = orchestrator,
		themeIdx = themeIdx,
		theme = theme,
		palette = palette,
		activeTab = "",
		lastActiveCount = -1,
		tabs = {},
		tabButtons = {},
		tabDots = {},
		pages = {},
		refreshers = {},
		connections = {},
		settingsBtn = nil,
		tickerThread = nil,
		running = true,
	}, AutoHub)

	-- Paint initial theme & pop window in!
	self:applyThemeVisuals()
	StudKit.tween(holderScale, 0.24, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

	-- Dragging by Header Bar
	local dragging = false
	local dragStart = Vector2.new(0, 0)
	local startPos = holder.Position
	table.insert(self.connections, header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = holder.Position
		end
	end))
	table.insert(self.connections, UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			holder.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))
	table.insert(self.connections, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))

	-- Settings Header Stud Shortcut Button
	local function mountSettingsHeaderBtn()
		local settingsGui = PlayerGui:FindFirstChild("Settings")
		local holderS = settingsGui and settingsGui:FindFirstChild("Holder")
		local sPanel = holderS and holderS:FindFirstChild("Panel")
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
			Size = UDim2.fromOffset(204, 54),
			BackgroundColor3 = self.theme.bar,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "⚡ Auto Hub v4",
			TextSize = 22,
			TextColor3 = self.theme.textMain,
			ZIndex = 9,
		}, sHeader)
		StudKit.upgradeButton(btn, self.theme, { lip = 5, corner = 8, stroke = 3, studs = true, studCols = 8, studRows = 2 })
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
	pcall(mountSettingsHeaderBtn)
	table.insert(self.connections, PlayerGui.ChildAdded:Connect(function(child)
		if child.Name == "Settings" then
			task.delay(0.2, function()
				pcall(mountSettingsHeaderBtn)
			end)
		end
	end))

	table.insert(self.connections, openBtn.Activated:Connect(function()
		self:setOpen(not self.holder.Visible)
	end))
	table.insert(self.connections, closeBtn.Activated:Connect(function()
		self:setOpen(false)
	end))
	table.insert(self.connections, themeBtn.Activated:Connect(function()
		local nextIdx = (self.themeIdx % #StudKit.THEMES) + 1
		self:setTheme(nextIdx)
	end))

	if toggleKey then
		table.insert(self.connections, UserInputService.InputBegan:Connect(function(input, gp)
			if gp or UserInputService:GetFocusedTextBox() then
				return
			end
			if input.KeyCode == toggleKey then
				self:setOpen(not self.holder.Visible)
			end
		end))
	end

	self.tickerThread = task.spawn(function()
		while self.running do
			if self.orchestrator then
				local okT, raidOn, raidSec = pcall(function()
					return self.orchestrator:getRaidCountdown()
				end)
				local okC, candyOn, candySec = pcall(function()
					return self.orchestrator:getCandyCountdown()
				end)
				if okT and okC then
					local rTxt = raidOn and ("RAID " .. Utils.fmtTime(raidSec)) or ("Raid " .. Utils.fmtTime(raidSec))
					local cTxt = candyOn and ("SNOW " .. Utils.fmtTime(candySec)) or ("Snow " .. Utils.fmtTime(candySec))
					self.tickerLbl.Text = rTxt .. " · " .. cTxt
					if raidOn then
						self.tickerLbl.TextColor3 = self.palette.OffBright
					elseif candyOn then
						self.tickerLbl.TextColor3 = Color3.fromRGB(125, 226, 255)
					else
						self.tickerLbl.TextColor3 = self.palette.Gold
					end
				end
			end
			if self.holder.Visible then
				self:refresh()
			end
			task.wait(1.0)
		end
	end)

	return self
end

function AutoHub:applyThemeVisuals()
	local t = self.theme
	StudKit.syncPalette(self.palette, t)

	-- Outer chassis + shadow
	StudKit.ensureCorner(self.shadow, t.corner)
	self.panel.BackgroundColor3 = t.panel
	StudKit.ensureCorner(self.panel, t.corner)
	StudKit.ensureStroke(self.panel, t.panelStroke, t.ink, 0, true)

	-- Header bar + vivid gradient + procedural LEGO studs
	StudKit.ensureCorner(self.header, t.corner)
	self.headerGrad.Color = ColorSequence.new(
		StudKit.vivid(t.bar, t.vividTop[1], t.vividTop[2]),
		StudKit.vivid(t.bar, t.vividBot[1], t.vividBot[2])
	)
	self.headerBotSq.BackgroundColor3 = StudKit.vivid(t.bar, t.vividBot[1], t.vividBot[2])
	self.headerLine.BackgroundColor3 = t.ink
	StudKit.addStudPattern(self.header, t, {
		cols = 22,
		rows = 2,
		pipSize = 14,
		gap = 9,
		alpha = 0.80,
		offsetX = 8,
		offsetY = 5,
		zIndex = 13,
	})
	StudKit.outlineText(self.titleLbl, t, 2.6, "title")

	-- Ticker pill
	self.tickerWrap.BackgroundColor3 = t.track
	StudKit.ensureCorner(self.tickerWrap, math.min(10, t.btnCorner))
	StudKit.ensureStroke(self.tickerWrap, 2.4, t.ink, 0, true)
	StudKit.outlineText(self.tickerLbl, t, 1.5, "bold")

	-- Theme cycle button
	self.themeBtn.Text = t.icon .. " " .. t.name
	self.themeBtn.BackgroundColor3 = t.tabOn
	StudKit.upgradeButton(self.themeBtn, t, { lip = 3, corner = math.min(10, t.btnCorner), stroke = 2.4 })

	-- Square Close button
	self.closeOuter.BackgroundColor3 = t.ink
	StudKit.ensureCorner(self.closeOuter, math.min(10, t.btnCorner))
	StudKit.ensureCorner(self.closeBtn, math.max(3, math.min(9, t.btnCorner - 1)))
	self.closeGrad.Color = ColorSequence.new(StudKit.lighten(t.close, 0.14), StudKit.darken(t.close, 0.16))
	self.closeEdgeStroke.Color = t.closeEdge
	StudKit.outlineText(self.closeXLbl, t, 2.2, "title")

	-- Recessed Stud Body Well
	self.bodyWell.BackgroundColor3 = t.well
	StudKit.ensureCorner(self.bodyWell, math.max(4, t.corner - 1))
	StudKit.ensureStroke(self.bodyWell, 2.6, t.ink, 0, true)
	StudKit.addStudPattern(self.bodyWell, t, {
		cols = 16,
		rows = 11,
		pipSize = 18,
		gap = 14,
		alpha = 0.90,
		offsetX = 10,
		offsetY = 10,
		zIndex = 9,
	})

	-- Floating Top-Right Toggle Tile + Badge
	self.openBtn.BackgroundColor3 = t.bar
	self.openBtn.TextColor3 = t.textMain
	StudKit.upgradeButton(self.openBtn, t, {
		lip = 4,
		corner = t.btnCorner,
		stroke = 3,
		studs = true,
		studCols = 6,
		studRows = 2,
	})
	self.badge.BackgroundColor3 = t.on
	StudKit.ensureStroke(self.badge, 2, t.ink, 0, true)

	if self.settingsBtn and self.settingsBtn.Parent then
		self.settingsBtn.BackgroundColor3 = t.bar
		self.settingsBtn.TextColor3 = t.textMain
		StudKit.upgradeButton(self.settingsBtn, t, { lip = 5, corner = t.btnCorner, stroke = 3, studs = true, studCols = 8, studRows = 2 })
	end

	-- Repaint all tab buttons + active dots + all mounted pages
	for id, btn in pairs(self.tabButtons) do
		local isSel = (id == self.activeTab)
		btn.BackgroundColor3 = isSel and t.tabOn or t.tabOff
		btn.TextColor3 = Color3.new(1, 1, 1)
		StudKit.upgradeButton(btn, t, { lip = 4, corner = t.btnCorner, stroke = 2.5 })
		local dot = self.tabDots[id]
		if dot then
			dot.BackgroundColor3 = t.onBright
			StudKit.ensureStroke(dot, 1.5, t.ink, 0, true)
		end
	end
	for _, page in pairs(self.pages) do
		page.ScrollBarImageColor3 = t.tabOn
		StudKit.decoratePage(page, t, self.palette)
	end
end

function AutoHub:setTheme(nameOrIdx)
	local idx = StudKit.getThemeIndex(nameOrIdx)
	self.themeIdx = idx
	self.theme = StudKit.THEMES[idx]
	if self.orchestrator then
		self.orchestrator.uiTheme = self.theme.name
	end
	self:applyThemeVisuals()
	self:refresh()
	-- Quick celebratory scale punch on the window when switching theme
	self.holderScale.Scale = 0.96
	StudKit.tween(self.holderScale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
end

function AutoHub:setOpen(isOpen)
	if isOpen then
		self.holder.Visible = true
		self.holderScale.Scale = 0.72
		StudKit.tween(self.holderScale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		self.closeOuter.Rotation = -110
		StudKit.tween(self.closeOuter, 0.30, { Rotation = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		self:refresh()
	else
		local tw = StudKit.tween(self.holderScale, 0.13, { Scale = 0.78 }, Enum.EasingStyle.Back, Enum.EasingDirection.In)
		if tw then
			tw.Completed:Once(function()
				if self.holderScale.Scale < 0.85 then
					self.holder.Visible = false
				end
			end)
		else
			self.holder.Visible = false
		end
	end
end

function AutoHub:selectTab(tabId)
	self.activeTab = tabId
	for id, page in pairs(self.pages) do
		page.Visible = (id == tabId)
	end
	for id, btn in pairs(self.tabButtons) do
		local isSel = (id == tabId)
		btn.BackgroundColor3 = isSel and self.theme.tabOn or self.theme.tabOff
		btn.TextColor3 = Color3.new(1, 1, 1)
	end
end

function AutoHub:refresh()
	for _, fn in ipairs(self.refreshers) do
		pcall(fn)
	end
	local count = 0
	for _, tab in ipairs(self.tabs) do
		local ok, active = pcall(tab.isActive)
		local isOn = (ok and active == true)
		if isOn then
			count = count + 1
		end
		local dot = self.tabDots[tab.id]
		if dot then
			dot.Visible = isOn
		end
	end
	self.badge.Visible = count > 0
	self.badge.Text = tostring(count) .. " ON"
	if count ~= self.lastActiveCount and count > 0 then
		self.lastActiveCount = count
		self.badgeScale.Scale = 1.25
		StudKit.tween(self.badgeScale, 0.25, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	elseif count == 0 then
		self.lastActiveCount = 0
	end
end

function AutoHub:addTab(def)
	local make = Utils.make
	table.insert(self.tabs, def)
	local tabCount = #self.tabs

	local btn = make("TextButton", {
		LayoutOrder = tabCount,
		Size = UDim2.fromOffset(88, 32),
		BackgroundColor3 = self.theme.tabOff,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = def.label,
		TextSize = 11,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = 11,
	}, self.tabBar)
	StudKit.upgradeButton(btn, self.theme, { lip = 4, corner = self.theme.btnCorner, stroke = 2.5 })

	-- Active green indicator dot on tab corner
	local dot = make("Frame", {
		Name = "ActiveDot",
		Visible = false,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -3, 0, 2),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = self.theme.onBright,
		BorderSizePixel = 0,
		ZIndex = 16,
	}, btn)
	StudKit.ensureCorner(dot, 4)
	StudKit.ensureStroke(dot, 1.5, self.theme.ink, 0, true)

	self.tabButtons[def.id] = btn
	self.tabDots[def.id] = dot

	local page = make("ScrollingFrame", {
		Name = "Page_" .. def.id,
		Visible = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = self.theme.tabOn,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ZIndex = 11,
	}, self.body)
	make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, page)
	make("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8) }, page)
	self.pages[def.id] = page

	local okMount, refresher = pcall(def.mount, page, self.palette, function()
		self:refresh()
	end)
	if okMount and type(refresher) == "function" then
		table.insert(self.refreshers, refresher)
	else
		warn("[AutoHub v4.0] Tab mount error (" .. tostring(def.id) .. "): " .. tostring(refresher))
	end

	-- Transform all mounted cards, buttons & text inside this tab to Stud-UI style!
	StudKit.decoratePage(page, self.theme, self.palette)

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
