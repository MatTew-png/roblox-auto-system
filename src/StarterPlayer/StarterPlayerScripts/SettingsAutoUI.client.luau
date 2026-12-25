--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local AutoToggle: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AutoToggle")

local GUI_NAME = "SettingsGui"

-- 1) Kill ตัวเก่าทันทีถ้ารันซ้ำ (การ Destroy จะทริกเกอร์ cleanup ของตัวเก่าอัตโนมัติ)
local oldGui = PlayerGui:FindFirstChild(GUI_NAME)
if oldGui then
	oldGui:Destroy()
end

-- 2) จัดการ Lifecycle / Cleanup ของรอบปัจจุบัน
local connections: { RBXScriptConnection } = {}
local threads: { thread } = {}

local function trackConn(conn: RBXScriptConnection): RBXScriptConnection
	table.insert(connections, conn)
	return conn
end

local function cleanup()
	for _, conn in connections do
		if conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(connections)

	for _, th in threads do
		pcall(task.cancel, th)
	end
	table.clear(threads)
end

type AutoMode = "Train" | "Roll" | "RankUp"

type ToggleItem = {
	Mode: AutoMode,
	Title: string,
	Desc: string,
}

local ITEMS: { ToggleItem } = {
	{ Mode = "Train",  Title = "Auto Train",   Desc = "ฝึกตีกระสอบเพิ่ม Power อัตโนมัติ" },
	{ Mode = "Roll",   Title = "Auto Roll",    Desc = "สุ่มอาวุธอัตโนมัติเมื่อครบรอบ" },
	{ Mode = "RankUp", Title = "Auto Rank Up", Desc = "เลื่อน Rank อัตโนมัติเมื่อ Power ถึงเกณฑ์" },
}

local COLORS = {
	PanelBg = Color3.fromRGB(22, 25, 36),
	RowBg = Color3.fromRGB(32, 37, 54),
	Stroke = Color3.fromRGB(64, 72, 102),
	TextMain = Color3.fromRGB(245, 247, 255),
	TextSub = Color3.fromRGB(165, 175, 205),
	TrackOff = Color3.fromRGB(62, 68, 92),
	TrackOn = Color3.fromRGB(56, 204, 118),
	Knob = Color3.fromRGB(255, 255, 255),
}

local TWEEN_INFO = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- ลบหมวด Auto เก่าออกจาก Container เดิม (กรณีเอาไปแปะใน Settings เดิม)
local function clearOldAutoSection(container: GuiObject)
	for _, child in container:GetChildren() do
		if child.Name == "AutoSectionHeader" or string.sub(child.Name, 1, 8) == "AutoRow_" then
			child:Destroy()
		end
	end
end

-- สร้างแถว Toggle 1 แถว
local function createToggleRow(parent: Instance, item: ToggleItem, order: number)
	local row = Instance.new("Frame")
	row.Name = "AutoRow_" .. item.Mode
	row.Size = UDim2.new(1, 0, 0, 64)
	row.BackgroundColor3 = COLORS.RowBg
	row.LayoutOrder = order
	row.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = row

	local stroke = Instance.new("UIStroke")
	stroke.Color = COLORS.Stroke
	stroke.Thickness = 1.5
	stroke.Parent = row

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(16, 10)
	title.Size = UDim2.new(1, -104, 0, 22)
	title.Font = Enum.Font.GothamBold
	title.Text = item.Title
	title.TextColor3 = COLORS.TextMain
	title.TextSize = 18
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = row

	local desc = Instance.new("TextLabel")
	desc.BackgroundTransparency = 1
	desc.Position = UDim2.fromOffset(16, 34)
	desc.Size = UDim2.new(1, -104, 0, 18)
	desc.Font = Enum.Font.Gotham
	desc.Text = item.Desc
	desc.TextColor3 = COLORS.TextSub
	desc.TextSize = 13
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.Parent = row

	local switchBtn = Instance.new("TextButton")
	switchBtn.Name = "Switch"
	switchBtn.Text = ""
	switchBtn.AutoButtonColor = false
	switchBtn.AnchorPoint = Vector2.new(1, 0.5)
	switchBtn.Position = UDim2.new(1, -16, 0.5, 0)
	switchBtn.Size = UDim2.fromOffset(58, 30)
	switchBtn.BackgroundColor3 = COLORS.TrackOff
	switchBtn.Parent = row

	local switchCorner = Instance.new("UICorner")
	switchCorner.CornerRadius = UDim.new(1, 0)
	switchCorner.Parent = switchBtn

	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.Position = UDim2.new(0, 3, 0.5, 0)
	knob.Size = UDim2.fromOffset(24, 24)
	knob.BackgroundColor3 = COLORS.Knob
	knob.Parent = switchBtn

	local knobCorner = Instance.new("UICorner")
	knobCorner.CornerRadius = UDim.new(1, 0)
	knobCorner.Parent = knob

	local attrName = "Auto_" .. item.Mode

	local function refresh(animate: boolean)
		local isOn = LocalPlayer:GetAttribute(attrName) == true
		local targetColor = if isOn then COLORS.TrackOn else COLORS.TrackOff
		local targetPos = if isOn then UDim2.new(1, -27, 0.5, 0) else UDim2.new(0, 3, 0.5, 0)

		if animate then
			TweenService:Create(switchBtn, TWEEN_INFO, { BackgroundColor3 = targetColor }):Play()
			TweenService:Create(knob, TWEEN_INFO, { Position = targetPos }):Play()
		else
			switchBtn.BackgroundColor3 = targetColor
			knob.Position = targetPos
		end
	end

	trackConn(switchBtn.Activated:Connect(function()
		local current = LocalPlayer:GetAttribute(attrName) == true
		AutoToggle:FireServer(item.Mode, not current)
	end))

	trackConn(LocalPlayer:GetAttributeChangedSignal(attrName):Connect(function()
		refresh(true)
	end))

	refresh(false)
end

-- แปะหมวด Automation ลงใน Settings Frame ใดก็ได้ (ลบของเก่าก่อนสร้างใหม่)
local function mountAutoSection(container: GuiObject, startOrder: number?)
	clearOldAutoSection(container)
	local baseOrder = startOrder or 100

	local header = Instance.new("TextLabel")
	header.Name = "AutoSectionHeader"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 24)
	header.Font = Enum.Font.GothamBold
	header.Text = "AUTOMATION"
	header.TextColor3 = COLORS.TextSub
	header.TextSize = 13
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.LayoutOrder = baseOrder
	header.Parent = container

	for i, item in ITEMS do
		createToggleRow(container, item, baseOrder + i)
	end
end

-- === สร้างหน้า Settings ===
local gui = Instance.new("ScreenGui")
gui.Name = GUI_NAME
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = PlayerGui

gui.Destroying:Connect(cleanup)

local openBtn = Instance.new("TextButton")
openBtn.Name = "OpenSettings"
openBtn.AnchorPoint = Vector2.new(1, 0)
openBtn.Position = UDim2.new(1, -18, 0, 18)
openBtn.Size = UDim2.fromOffset(118, 40)
openBtn.BackgroundColor3 = COLORS.PanelBg
openBtn.Font = Enum.Font.GothamBold
openBtn.Text = "Settings"
openBtn.TextColor3 = COLORS.TextMain
openBtn.TextSize = 16
openBtn.Parent = gui

local openCorner = Instance.new("UICorner")
openCorner.CornerRadius = UDim.new(0, 10)
openCorner.Parent = openBtn

local openStroke = Instance.new("UIStroke")
openStroke.Color = COLORS.Stroke
openStroke.Thickness = 1.5
openStroke.Parent = openBtn

local panel = Instance.new("Frame")
panel.Name = "SettingsPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.fromOffset(440, 340)
panel.BackgroundColor3 = COLORS.PanelBg
panel.Visible = false
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 14)
panelCorner.Parent = panel

local panelStroke = Instance.new("UIStroke")
panelStroke.Color = COLORS.Stroke
panelStroke.Thickness = 2
panelStroke.Parent = panel

local titleLbl = Instance.new("TextLabel")
titleLbl.BackgroundTransparency = 1
titleLbl.Position = UDim2.fromOffset(20, 14)
titleLbl.Size = UDim2.new(1, -70, 0, 32)
titleLbl.Font = Enum.Font.GothamBold
titleLbl.Text = "Settings"
titleLbl.TextColor3 = COLORS.TextMain
titleLbl.TextSize = 22
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.Parent = panel

local closeBtn = Instance.new("TextButton")
closeBtn.AnchorPoint = Vector2.new(1, 0)
closeBtn.Position = UDim2.new(1, -14, 0, 14)
closeBtn.Size = UDim2.fromOffset(32, 32)
closeBtn.BackgroundColor3 = COLORS.RowBg
closeBtn.Font = Enum.Font.GothamBold
closeBtn.Text = "X"
closeBtn.TextColor3 = COLORS.TextMain
closeBtn.TextSize = 16
closeBtn.Parent = panel

local closeCorner = Instance.new("UICorner")
closeCorner.CornerRadius = UDim.new(0, 8)
closeCorner.Parent = closeBtn

local list = Instance.new("ScrollingFrame")
list.Name = "List"
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.Position = UDim2.fromOffset(16, 56)
list.Size = UDim2.new(1, -32, 1, -72)
list.ScrollBarThickness = 4
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.CanvasSize = UDim2.new()
list.Parent = panel

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 10)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = list

local padding = Instance.new("UIPadding")
padding.PaddingTop = UDim.new(0, 4)
padding.PaddingBottom = UDim.new(0, 4)
padding.PaddingLeft = UDim.new(0, 2)
padding.PaddingRight = UDim.new(0, 2)
padding.Parent = list

mountAutoSection(list, 1)

trackConn(openBtn.Activated:Connect(function()
	panel.Visible = not panel.Visible
end))

trackConn(closeBtn.Activated:Connect(function()
	panel.Visible = false
end))
