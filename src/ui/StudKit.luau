--[[
	StudKit v4.0 — Pure Lua 5.1 / Luau Stud-UI Visual System (Executor-Safe)
	Adapted from stud-ui (KitUI + KitSkins):
	- 3D chunky toy-brick bevels (Lip + vivid HSV Face gradient + glossy top Rim + thick ink UIStroke)
	- Zero-asset procedural LEGO stud pattern (works 100% in live executors without local Studio files)
	- Tactile hover/press UIScale + physical brick depression + sweeping light Shine band
	- 6 curated live-switchable themes: Stud, Space, Lava, Candy, Frost, Royal
	- Pure Lua 5.1 / Luau (zero type annotations, zero `::` casts)
]]

local TweenService = game:GetService("TweenService")
local Utils = require(script.Parent.Parent.core.Utils)

local StudKit = {}

local rgb = Color3.fromRGB

local function makeFont(familyName, weight, fallbackEnum)
	local ok, f = pcall(function()
		return Font.new("rbxasset://fonts/families/" .. familyName .. ".json", weight or Enum.FontWeight.ExtraBold)
	end)
	if ok and f then
		return f, nil
	end
	return nil, fallbackEnum or Enum.Font.GothamBold
end

local FONT_TITLE, FONT_TITLE_ENUM = makeFont("FredokaOne", Enum.FontWeight.Regular, Enum.Font.GothamBlack)
local FONT_BOLD, FONT_BOLD_ENUM = makeFont("BuilderSans", Enum.FontWeight.ExtraBold, Enum.Font.GothamBold)
local FONT_BODY, FONT_BODY_ENUM = makeFont("BuilderSans", Enum.FontWeight.Bold, Enum.Font.GothamMedium)

function StudKit.applyFont(lbl, role)
	if role == "title" then
		if FONT_TITLE then
			lbl.FontFace = FONT_TITLE
		else
			lbl.Font = FONT_TITLE_ENUM
		end
	elseif role == "body" then
		if FONT_BODY then
			lbl.FontFace = FONT_BODY
		else
			lbl.Font = FONT_BODY_ENUM
		end
	else
		if FONT_BOLD then
			lbl.FontFace = FONT_BOLD
		else
			lbl.Font = FONT_BOLD_ENUM
		end
	end
end

function StudKit.vivid(c, ks, kv)
	local h, s, v = c:ToHSV()
	return Color3.fromHSV(h, math.min(1, s * (ks or 1.2)), math.clamp(v * (kv or 1.15), 0, 1))
end

function StudKit.lighten(c, k)
	return c:Lerp(Color3.new(1, 1, 1), k or 0.18)
end

function StudKit.darken(c, k)
	return c:Lerp(Color3.new(0, 0, 0), k or 0.35)
end

function StudKit.tween(inst, duration, goal, style, dir)
	local ok, t = pcall(function()
		local tw = TweenService:Create(
			inst,
			TweenInfo.new(duration or 0.14, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out),
			goal
		)
		tw:Play()
		return tw
	end)
	return ok and t or nil
end

-- 6 Curated Stud-UI Themes (derived directly from KitSkins.themes)
StudKit.THEMES = {
	{
		name = "Stud",
		icon = "🧱",
		studShape = "square",
		corner = 8,
		btnCorner = 7,
		stroke = 3,
		panelStroke = 4,
		lip = 4,
		ink = rgb(22, 24, 32),
		textStroke = rgb(18, 18, 24),
		panel = rgb(62, 68, 82),
		well = rgb(28, 42, 74),
		bar = rgb(130, 50, 255),
		close = rgb(255, 25, 50),
		closeEdge = rgb(255, 255, 255),
		card = rgb(22, 92, 186),
		track = rgb(30, 34, 46),
		tabOn = rgb(255, 205, 0),
		tabOff = rgb(94, 104, 126),
		btnAlt = rgb(78, 92, 122),
		accent = rgb(0, 168, 255),
		accentDim = rgb(16, 134, 245),
		on = rgb(44, 208, 44),
		onBright = rgb(100, 255, 90),
		off = rgb(235, 42, 62),
		offBright = rgb(255, 110, 125),
		gold = rgb(255, 224, 36),
		warn = rgb(255, 162, 48),
		purple = rgb(156, 72, 255),
		pink = rgb(255, 86, 182),
		textMain = rgb(255, 255, 255),
		textSub = rgb(212, 224, 246),
		rimColor = rgb(255, 255, 255),
		rimAlpha = 0.36,
		vividTop = { 1.18, 1.16 },
		vividBot = { 1.25, 0.88 },
	},
	{
		name = "Space",
		icon = "🚀",
		studShape = "grid",
		corner = 5,
		btnCorner = 5,
		stroke = 3,
		panelStroke = 4,
		lip = 4,
		ink = rgb(6, 10, 28),
		textStroke = rgb(4, 6, 18),
		panel = rgb(22, 38, 94),
		well = rgb(12, 20, 54),
		bar = rgb(0, 198, 255),
		close = rgb(255, 36, 96),
		closeEdge = rgb(255, 255, 255),
		card = rgb(24, 66, 152),
		track = rgb(8, 14, 36),
		tabOn = rgb(255, 222, 24),
		tabOff = rgb(46, 66, 126),
		btnAlt = rgb(42, 62, 116),
		accent = rgb(0, 232, 255),
		accentDim = rgb(22, 112, 245),
		on = rgb(26, 218, 106),
		onBright = rgb(90, 255, 160),
		off = rgb(238, 36, 92),
		offBright = rgb(255, 105, 150),
		gold = rgb(255, 232, 42),
		warn = rgb(255, 136, 36),
		purple = rgb(150, 58, 255),
		pink = rgb(255, 58, 208),
		textMain = rgb(255, 255, 255),
		textSub = rgb(172, 216, 255),
		rimColor = rgb(140, 240, 255),
		rimAlpha = 0.32,
		vividTop = { 1.24, 1.18 },
		vividBot = { 1.28, 0.80 },
	},
	{
		name = "Lava",
		icon = "🌋",
		studShape = "square",
		corner = 4,
		btnCorner = 4,
		stroke = 3,
		panelStroke = 4,
		lip = 5,
		ink = rgb(24, 6, 2),
		textStroke = rgb(28, 6, 2),
		panel = rgb(46, 30, 26),
		well = rgb(28, 16, 14),
		bar = rgb(255, 92, 0),
		close = rgb(62, 16, 10),
		closeEdge = rgb(255, 210, 80),
		card = rgb(138, 42, 22),
		track = rgb(20, 10, 8),
		tabOn = rgb(255, 204, 24),
		tabOff = rgb(86, 52, 44),
		btnAlt = rgb(84, 48, 40),
		accent = rgb(255, 198, 48),
		accentDim = rgb(228, 96, 18),
		on = rgb(84, 208, 32),
		onBright = rgb(146, 255, 86),
		off = rgb(222, 24, 34),
		offBright = rgb(255, 96, 102),
		gold = rgb(255, 214, 38),
		warn = rgb(255, 146, 40),
		purple = rgb(154, 38, 224),
		pink = rgb(255, 54, 120),
		textMain = rgb(255, 255, 255),
		textSub = rgb(255, 202, 166),
		rimColor = rgb(255, 184, 60),
		rimAlpha = 0.34,
		vividTop = { 1.18, 1.16 },
		vividBot = { 1.30, 0.72 },
	},
	{
		name = "Candy",
		icon = "🍬",
		studShape = "round",
		corner = 14,
		btnCorner = 12,
		stroke = 3,
		panelStroke = 4,
		lip = 5,
		ink = rgb(98, 26, 84),
		textStroke = rgb(92, 20, 78),
		panel = rgb(174, 126, 228),
		well = rgb(124, 78, 178),
		bar = rgb(255, 92, 180),
		close = rgb(140, 62, 225),
		closeEdge = rgb(255, 255, 255),
		card = rgb(92, 128, 240),
		track = rgb(98, 52, 142),
		tabOn = rgb(255, 212, 48),
		tabOff = rgb(144, 98, 196),
		btnAlt = rgb(126, 86, 186),
		accent = rgb(64, 228, 244),
		accentDim = rgb(72, 142, 252),
		on = rgb(48, 212, 122),
		onBright = rgb(110, 255, 174),
		off = rgb(242, 48, 92),
		offBright = rgb(255, 122, 152),
		gold = rgb(255, 232, 74),
		warn = rgb(255, 156, 62),
		purple = rgb(164, 88, 255),
		pink = rgb(255, 96, 194),
		textMain = rgb(255, 255, 255),
		textSub = rgb(248, 232, 255),
		rimColor = rgb(255, 255, 255),
		rimAlpha = 0.28,
		vividTop = { 0.96, 1.14 },
		vividBot = { 1.10, 0.94 },
	},
	{
		name = "Frost",
		icon = "❄️",
		studShape = "grid",
		corner = 10,
		btnCorner = 9,
		stroke = 3,
		panelStroke = 4,
		lip = 4,
		ink = rgb(16, 44, 102),
		textStroke = rgb(12, 34, 86),
		panel = rgb(126, 178, 232),
		well = rgb(46, 92, 158),
		bar = rgb(36, 148, 246),
		close = rgb(242, 44, 78),
		closeEdge = rgb(255, 255, 255),
		card = rgb(30, 108, 206),
		track = rgb(24, 58, 114),
		tabOn = rgb(255, 214, 48),
		tabOff = rgb(74, 124, 188),
		btnAlt = rgb(58, 106, 172),
		accent = rgb(94, 232, 255),
		accentDim = rgb(38, 134, 242),
		on = rgb(34, 206, 136),
		onBright = rgb(104, 252, 186),
		off = rgb(236, 44, 76),
		offBright = rgb(255, 116, 138),
		gold = rgb(255, 224, 62),
		warn = rgb(255, 148, 56),
		purple = rgb(140, 96, 252),
		pink = rgb(255, 108, 194),
		textMain = rgb(255, 255, 255),
		textSub = rgb(224, 242, 255),
		rimColor = rgb(232, 250, 255),
		rimAlpha = 0.28,
		vividTop = { 0.98, 1.15 },
		vividBot = { 1.16, 0.90 },
	},
	{
		name = "Royal",
		icon = "👑",
		studShape = "square",
		corner = 6,
		btnCorner = 6,
		stroke = 3,
		panelStroke = 4,
		lip = 5,
		ink = rgb(46, 10, 20),
		textStroke = rgb(38, 8, 16),
		panel = rgb(108, 24, 58),
		well = rgb(62, 14, 34),
		bar = rgb(216, 158, 22),
		close = rgb(224, 26, 66),
		closeEdge = rgb(255, 224, 120),
		card = rgb(124, 34, 86),
		track = rgb(46, 10, 24),
		tabOn = rgb(255, 208, 42),
		tabOff = rgb(134, 48, 82),
		btnAlt = rgb(118, 42, 76),
		accent = rgb(255, 218, 84),
		accentDim = rgb(46, 106, 236),
		on = rgb(22, 198, 110),
		onBright = rgb(90, 248, 164),
		off = rgb(224, 26, 66),
		offBright = rgb(255, 102, 132),
		gold = rgb(255, 222, 92),
		warn = rgb(255, 148, 34),
		purple = rgb(152, 54, 232),
		pink = rgb(242, 68, 154),
		textMain = rgb(255, 244, 206),
		textSub = rgb(238, 204, 154),
		rimColor = rgb(255, 214, 82),
		rimAlpha = 0.34,
		vividTop = { 1.12, 1.12 },
		vividBot = { 1.24, 0.76 },
	},
}

function StudKit.getThemeIndex(nameOrIdx)
	if type(nameOrIdx) == "number" then
		return math.clamp(math.floor(nameOrIdx), 1, #StudKit.THEMES)
	end
	if type(nameOrIdx) == "string" then
		for i, t in ipairs(StudKit.THEMES) do
			if string.lower(t.name) == string.lower(nameOrIdx) then
				return i
			end
		end
	end
	return 1
end

function StudKit.getTheme(nameOrIdx)
	return StudKit.THEMES[StudKit.getThemeIndex(nameOrIdx)]
end

-- Syncs the shared palette table in-place so all mounted modules read the active theme colors
function StudKit.syncPalette(palette, theme)
	palette.Bg = theme.track
	palette.Panel = theme.panel
	palette.Well = theme.well
	palette.Bar = theme.bar
	palette.Card = theme.card
	palette.BtnAlt = theme.btnAlt
	palette.Stroke = theme.ink
	palette.Ink = theme.ink
	palette.TextMain = theme.textMain
	palette.TextSub = theme.textSub
	palette.TextStroke = theme.textStroke
	palette.Accent = theme.accent
	palette.AccentDim = theme.accentDim
	palette.On = theme.on
	palette.OnBright = theme.onBright
	palette.Off = theme.off
	palette.OffBright = theme.offBright
	palette.Gold = theme.gold
	palette.Warn = theme.warn
	palette.Purple = theme.purple
	palette.Pink = theme.pink
	palette.TabOn = theme.tabOn
	palette.TabOff = theme.tabOff
	palette.Theme = theme
	return palette
end

function StudKit.ensureCorner(inst, px)
	local c = inst:FindFirstChildOfClass("UICorner")
	if not c then
		c = Utils.make("UICorner", {}, inst)
	end
	c.CornerRadius = UDim.new(0, px or 8)
	return c
end

function StudKit.ensureStroke(inst, thickness, color, transparency, borderMode)
	local st = inst:FindFirstChild("StudStroke")
	if not st then
		-- Reuse an existing unnamed UIStroke if present so we don't stack duplicates
		for _, ch in ipairs(inst:GetChildren()) do
			if ch:IsA("UIStroke") then
				st = ch
				st.Name = "StudStroke"
				break
			end
		end
	end
	if not st then
		st = Utils.make("UIStroke", { Name = "StudStroke" }, inst)
	end
	st.Thickness = thickness or 2.5
	st.Color = color or rgb(22, 24, 32)
	st.Transparency = transparency or 0
	st.LineJoinMode = Enum.LineJoinMode.Round
	st.ApplyStrokeMode = borderMode and Enum.ApplyStrokeMode.Border or Enum.ApplyStrokeMode.Contextual
	return st
end

function StudKit.outlineText(lbl, theme, thickness, role)
	if role then
		StudKit.applyFont(lbl, role)
	end
	local st = StudKit.ensureStroke(lbl, thickness or 1.6, theme.textStroke, 0, false)
	return st
end

-- Zero-asset procedural LEGO stud tile overlay (lightweight embossed studs, zero HTTP fetch!)
function StudKit.addStudPattern(parent, theme, opts)
	local old = parent:FindFirstChild("StudPattern")
	if old then
		old:Destroy()
	end
	local cols = (opts and opts.cols) or 16
	local rows = (opts and opts.rows) or 2
	local pipSize = (opts and opts.pipSize) or 14
	local gap = (opts and opts.gap) or 10
	local alpha = (opts and opts.alpha) or 0.80
	local z = (opts and opts.zIndex) or (parent.ZIndex + 1)

	local wrap = Utils.make("Frame", {
		Name = "StudPattern",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		ZIndex = z,
	}, parent)
	local c = parent:FindFirstChildOfClass("UICorner")
	if c then
		c:Clone().Parent = wrap
	end

	local shape = (opts and opts.shape) or theme.studShape or "square"
	local step = pipSize + gap
	local startX = (opts and opts.offsetX) or 8
	local startY = (opts and opts.offsetY) or 6
	local radius = (shape == "round") and UDim.new(1, 0) or (shape == "grid" and UDim.new(0, 2) or UDim.new(0, 3))

	for r = 0, rows - 1 do
		for col = 0, cols - 1 do
			local pip = Utils.make("Frame", {
				Name = "P",
				BackgroundColor3 = Color3.new(1, 1, 1),
				BackgroundTransparency = alpha,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(startX + col * step, startY + r * step),
				Size = UDim2.fromOffset(pipSize, pipSize),
				ZIndex = z,
			}, wrap)
			Utils.make("UICorner", { CornerRadius = radius }, pip)
			Utils.make("UIStroke", {
				Color = Color3.new(0, 0, 0),
				Thickness = 1.2,
				Transparency = math.clamp(alpha - 0.04, 0.55, 0.92),
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}, pip)
		end
	end
	return wrap
end

-- Sweeping diagonal shine band (from KitUI.shine) for hero buttons like Autopilot!
function StudKit.addShine(face, everySec)
	local old = face:FindFirstChild("StudShine")
	if old then
		return old
	end
	local wrap = Utils.make("Frame", {
		Name = "StudShine",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		ZIndex = face.ZIndex + 1,
	}, face)
	local c = face:FindFirstChildOfClass("UICorner")
	if c then
		c:Clone().Parent = wrap
	end
	local band = Utils.make("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = face.ZIndex + 1,
	}, wrap)
	local g = Utils.make("UIGradient", {
		Rotation = 22,
		Offset = Vector2.new(-1.3, 0),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.38, 1),
			NumberSequenceKeypoint.new(0.48, 0.62),
			NumberSequenceKeypoint.new(0.52, 0.62),
			NumberSequenceKeypoint.new(0.62, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, band)
	task.spawn(function()
		task.wait(1.2)
		while wrap.Parent do
			g.Offset = Vector2.new(-1.3, 0)
			StudKit.tween(g, 0.72, { Offset = Vector2.new(1.3, 0) }, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
			task.wait(everySec or 4.2)
		end
	end)
	return wrap
end

-- Paints a 3D toy-brick bevel (Lip + Face gradient + top Rim + ink stroke) on any target color
local function paintBevel(lipFrame, faceFrame, rimStroke, baseColor, theme)
	local vBase = StudKit.vivid(baseColor, 1.15, 1.0)
	local lipGrad = lipFrame:FindFirstChild("StudLipGrad")
	if not lipGrad then
		lipGrad = Utils.make("UIGradient", { Name = "StudLipGrad", Rotation = 90 }, lipFrame)
	end
	lipFrame.BackgroundColor3 = Color3.new(1, 1, 1)
	lipGrad.Color = ColorSequence.new(StudKit.darken(vBase, 0.36), StudKit.darken(vBase, 0.56))

	local faceGrad = faceFrame:FindFirstChild("StudFaceGrad")
	if not faceGrad then
		faceGrad = Utils.make("UIGradient", { Name = "StudFaceGrad", Rotation = 90 }, faceFrame)
	end
	faceFrame.BackgroundColor3 = Color3.new(1, 1, 1)
	local vt = theme.vividTop or { 1.18, 1.16 }
	local vb = theme.vividBot or { 1.25, 0.88 }
	faceGrad.Color = ColorSequence.new(StudKit.vivid(baseColor, vt[1], vt[2]), StudKit.vivid(baseColor, vb[1], vb[2]))

	if rimStroke then
		rimStroke.Color = theme.rimColor or Color3.new(1, 1, 1)
		rimStroke.Transparency = theme.rimAlpha or 0.36
	end
end

-- Upgrades any standard TextButton into a tactile 3D Stud-UI toy-brick button
-- Modules continue mutating `btn.BackgroundColor3` and `btn.Text` normally — StudKit mirrors them live!
function StudKit.upgradeButton(btn, theme, opts)
	local lipPx = (opts and opts.lip) or theme.lip or 4
	local cornerPx = (opts and opts.corner) or theme.btnCorner or 7
	local strokePx = (opts and opts.stroke) or theme.stroke or 2.5
	local isHero = (opts and opts.hero) == true
	local showStuds = (opts and opts.studs) == true

	-- Remove any old flat UIStroke directly on btn (Lip owns the crisp ink border)
	for _, ch in ipairs(btn:GetChildren()) do
		if ch:IsA("UIStroke") then
			ch.Thickness = 0
			ch.Transparency = 1
		end
	end

	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.BackgroundTransparency = 1
	btn.TextTransparency = 1

	local lip = btn:FindFirstChild("StudLip")
	local face = btn:FindFirstChild("StudFace")
	local rimFrame = face and face:FindFirstChild("StudRim")
	local rimStroke = rimFrame and rimFrame:FindFirstChild("StudRimStroke")
	local lbl = face and face:FindFirstChild("StudLabel")
	local firstTime = (lip == nil)
	local paletteRef = opts and opts.palette

	if firstTime then
		if paletteRef then
			if btn.BackgroundColor3 == paletteRef.Purple then
				btn:SetAttribute("StudStaticRole", "Purple")
			elseif btn.BackgroundColor3 == paletteRef.BtnAlt then
				btn:SetAttribute("StudStaticRole", "BtnAlt")
			end
		end
		lip = Utils.make("Frame", {
			Name = "StudLip",
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = btn.ZIndex,
		}, btn)

		face = Utils.make("Frame", {
			Name = "StudFace",
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(1, 0, 1, -lipPx),
			ZIndex = btn.ZIndex + 1,
		}, btn)

		rimFrame = Utils.make("Frame", {
			Name = "StudRim",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -4, 1, -4),
			ZIndex = face.ZIndex + 1,
		}, face)
		rimStroke = Utils.make("UIStroke", {
			Name = "StudRimStroke",
			Thickness = 1.8,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			LineJoinMode = Enum.LineJoinMode.Round,
		}, rimFrame)
		Utils.make("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.45, 0.6),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, rimStroke)

		lbl = Utils.make("TextLabel", {
			Name = "StudLabel",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(4, 0),
			Size = UDim2.new(1, -8, 1, 0),
			Text = btn.Text,
			TextSize = btn.TextSize,
			TextColor3 = btn.TextColor3,
			TextXAlignment = btn.TextXAlignment,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = face.ZIndex + 3,
		}, face)

		local scale = btn:FindFirstChild("StudScale") or Utils.make("UIScale", { Name = "StudScale", Scale = 1 }, btn)
		local pressed = false
		local function rest()
			local curLip = tonumber(btn:GetAttribute("StudLipPx")) or lipPx
			face.Position = UDim2.fromOffset(0, 0)
			face.Size = UDim2.new(1, 0, 1, -curLip)
			StudKit.tween(scale, 0.11, { Scale = 1 })
		end
		btn.MouseEnter:Connect(function()
			StudKit.tween(scale, 0.11, { Scale = isHero and 1.025 or 1.035 })
		end)
		btn.MouseLeave:Connect(function()
			pressed = false
			rest()
		end)
		btn.MouseButton1Down:Connect(function()
			pressed = true
			local curLip = tonumber(btn:GetAttribute("StudLipPx")) or lipPx
			face.Position = UDim2.fromOffset(0, math.max(1, curLip - 1))
			StudKit.tween(scale, 0.06, { Scale = 0.96 })
		end)
		btn.MouseButton1Up:Connect(function()
			if pressed then
				pressed = false
				rest()
			end
		end)

		btn:GetPropertyChangedSignal("Text"):Connect(function()
			lbl.Text = btn.Text
		end)
		btn:GetPropertyChangedSignal("TextColor3"):Connect(function()
			lbl.TextColor3 = btn.TextColor3
		end)
		btn:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			local t = StudKit.getTheme(btn:GetAttribute("StudTheme") or 1)
			paintBevel(lip, face, rimStroke, btn.BackgroundColor3, t)
		end)
	end

	btn:SetAttribute("StudTheme", theme.name)
	btn:SetAttribute("StudLipPx", lipPx)

	local staticRole = btn:GetAttribute("StudStaticRole")
	if paletteRef and type(staticRole) == "string" and paletteRef[staticRole] then
		btn.BackgroundColor3 = paletteRef[staticRole]
	end

	StudKit.ensureCorner(lip, cornerPx)
	StudKit.ensureStroke(lip, strokePx, theme.ink, 0, true)

	face.Size = UDim2.new(1, 0, 1, -lipPx)
	StudKit.ensureCorner(face, cornerPx)
	StudKit.ensureCorner(rimFrame, math.max(2, cornerPx - 2))

	StudKit.applyFont(lbl, isHero and "bold" or "bold")
	lbl.Text = btn.Text
	lbl.TextSize = btn.TextSize
	lbl.TextColor3 = btn.TextColor3
	StudKit.outlineText(lbl, theme, isHero and 2.0 or 1.6)

	paintBevel(lip, face, rimStroke, btn.BackgroundColor3, theme)

	if showStuds then
		StudKit.addStudPattern(face, theme, {
			cols = (opts and opts.studCols) or 14,
			rows = (opts and opts.studRows) or 2,
			pipSize = 11,
			gap = 9,
			alpha = 0.84,
			offsetX = 6,
			offsetY = 4,
			zIndex = face.ZIndex + 1,
		})
	end

	if isHero then
		StudKit.addShine(face, 4.5)
	end

	return btn
end

-- Upgrades a module telemetry card Frame into a 3D Stud-UI bevelled toy-brick card
function StudKit.upgradeCard(card, theme)
	local lipPx = theme.lip or 4
	local cornerPx = theme.corner or 8
	local strokePx = theme.stroke or 3

	card.BorderSizePixel = 0
	card.BackgroundColor3 = Color3.new(1, 1, 1)
	StudKit.ensureCorner(card, cornerPx)
	StudKit.ensureStroke(card, strokePx, theme.ink, 0, true)

	local lipGrad = card:FindFirstChild("StudLipGrad")
	if not lipGrad then
		lipGrad = Utils.make("UIGradient", { Name = "StudLipGrad", Rotation = 90 }, card)
	end
	local base = theme.card
	local vBase = StudKit.vivid(base, 1.1, 0.96)
	lipGrad.Color = ColorSequence.new(StudKit.darken(vBase, 0.42), StudKit.darken(vBase, 0.62))

	local face = card:FindFirstChild("StudCardFace")
	if not face then
		face = Utils.make("Frame", {
			Name = "StudCardFace",
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(1, 0, 1, -lipPx),
			ZIndex = math.max(1, card.ZIndex),
		}, card)
	end
	face.Size = UDim2.new(1, 0, 1, -lipPx)
	face.BackgroundColor3 = Color3.new(1, 1, 1)
	StudKit.ensureCorner(face, cornerPx)

	local fGrad = face:FindFirstChild("StudFaceGrad")
	if not fGrad then
		fGrad = Utils.make("UIGradient", { Name = "StudFaceGrad", Rotation = 90 }, face)
	end
	-- Deep saturated card face so gold / cyan / white telemetry text pops cleanly
	fGrad.Color = ColorSequence.new(StudKit.darken(base, 0.10), StudKit.darken(base, 0.34))

	local rim = face:FindFirstChild("StudRim")
	if not rim then
		rim = Utils.make("Frame", {
			Name = "StudRim",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -4, 1, -4),
			ZIndex = face.ZIndex + 1,
		}, face)
		local rs = Utils.make("UIStroke", {
			Name = "StudRimStroke",
			Thickness = 1.8,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			LineJoinMode = Enum.LineJoinMode.Round,
		}, rim)
		Utils.make("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.4, 0.65),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, rs)
	end
	StudKit.ensureCorner(rim, math.max(2, cornerPx - 2))
	local rimStroke = rim:FindFirstChild("StudRimStroke")
	if rimStroke then
		rimStroke.Color = theme.rimColor or Color3.new(1, 1, 1)
		rimStroke.Transparency = theme.rimAlpha or 0.38
	end

	StudKit.addStudPattern(face, theme, {
		cols = 18,
		rows = 3,
		pipSize = 12,
		gap = 12,
		alpha = 0.87,
		offsetX = 8,
		offsetY = 6,
		zIndex = face.ZIndex + 1,
	})

	-- Ensure all direct telemetry labels & progress bars sit crisply above StudCardFace with dark text outlines
	for _, ch in ipairs(card:GetChildren()) do
		if ch ~= face and ch:IsA("GuiObject") then
			ch.ZIndex = face.ZIndex + 3
			if ch:IsA("TextLabel") then
				StudKit.outlineText(ch, theme, 1.5, ch.TextSize >= 12 and "bold" or "body")
			elseif ch:IsA("Frame") then
				-- Progress bar container (e.g. AutoRankUp barBg)
				ch.BackgroundColor3 = theme.track
				StudKit.ensureCorner(ch, 6)
				StudKit.ensureStroke(ch, 2, theme.ink, 0, true)
				for _, sub in ipairs(ch:GetChildren()) do
					if sub:IsA("GuiObject") then
						sub.ZIndex = ch.ZIndex + (sub:IsA("TextLabel") and 2 or 1)
						if sub:IsA("TextLabel") then
							StudKit.outlineText(sub, theme, 1.4, "bold")
						end
					end
				end
			end
		end
	end
end

-- Recursively upgrades every card, button, and text label inside a mounted tab page
-- Calling this again after a theme switch cleanly repaints the entire page in-place!
function StudKit.decoratePage(page, theme, palette)
	for _, child in ipairs(page:GetChildren()) do
		if child:IsA("Frame") then
			if child.BackgroundTransparency < 0.5 then
				-- Top telemetry card
				StudKit.upgradeCard(child, theme)
			else
				-- Horizontal button row container
				for _, sub in ipairs(child:GetChildren()) do
					if sub:IsA("TextButton") then
						StudKit.upgradeButton(sub, theme, { lip = math.max(3, (theme.lip or 4) - 1), stroke = 2.5, palette = palette })
					end
				end
			end
		elseif child:IsA("TextButton") then
			local isHero = (child.LayoutOrder == 2) or (child.Size.Y.Offset >= 36)
			StudKit.upgradeButton(child, theme, {
				hero = isHero,
				studs = isHero,
				lip = isHero and (theme.lip or 4) or math.max(3, (theme.lip or 4) - 1),
				stroke = isHero and 3 or 2.5,
				palette = palette,
			})
		elseif child:IsA("TextLabel") then
			child.TextColor3 = theme.textSub
			StudKit.outlineText(child, theme, 1.3, "body")
		end
	end
end

return StudKit
