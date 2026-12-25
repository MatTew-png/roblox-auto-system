--[[
	WindUIHub v4.1 — Real WindUI (Pinned v1.6.66) Adapter for Destroy Planets Auto Hub
	- Loads pinned WindUI v1.6.66 cleanly (with GitHub release + raw fallback URLs)
	- Sidebar layout with 3 sections (Overview, Automation, Progression & UI), 8 tabs, Search bar,
	  live Raid/Candy Topbar Tags, real Rank ProgressBar, 16 WindUI themes, and zero-recursion state sync
	- Returns nil on load failure so init.client.luau seamlessly falls back to built-in Stud-UI AutoHub!
	- Pure Lua 5.1 / Luau (zero type annotations, zero `::` casts, zero `getfenv()`)
]]

local Players = game:GetService("Players")
local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local WindUIHub = {}
WindUIHub.__index = WindUIHub

local WINDUI_URLS = {
	"https://github.com/Footagesus/WindUI/releases/download/1.6.66/main.lua",
	"https://raw.githubusercontent.com/Footagesus/WindUI/1.6.66/dist/main.lua",
}

local WINDUI_THEMES = {
	"Dark",
	"Midnight",
	"Indigo",
	"Violet",
	"Rose",
	"Crimson",
	"Red",
	"Amber",
	"Emerald",
	"Plant",
	"Sky",
	"Monokai Pro",
	"Cotton Candy",
	"Mellowsi",
	"Light",
	"Rainbow",
}

local PRESET_LABELS = {
	Early = "Early (G1-2)",
	Mid = "Mid (G3-7)",
	Endgame = "Endgame (G8+)",
}

local LABEL_TO_PRESET = {
	["Early (G1-2)"] = "Early",
	["Mid (G3-7)"] = "Mid",
	["Endgame (G8+)"] = "Endgame",
}

local STRATEGY_LABELS = {
	Smart = "Smart (Pair-Bag + Break-Even)",
	PlanetFirst = "Planet First (เน้นตีดาว)",
	TrainFirst = "Train First (เน้นหมัด ≥80%)",
}

local LABEL_TO_STRATEGY = {
	["Smart (Pair-Bag + Break-Even)"] = "Smart",
	["Planet First (เน้นตีดาว)"] = "PlanetFirst",
	["Train First (เน้นหมัด ≥80%)"] = "TrainFirst",
}

local function loadWindUILibrary()
	for _, url in ipairs(WINDUI_URLS) do
		local ok, lib = pcall(function()
			local src = game:HttpGet(url)
			if type(src) ~= "string" or #src < 10000 then
				error("empty or invalid WindUI payload")
			end
			local fn, err = loadstring(src)
			if type(fn) ~= "function" then
				error("loadstring failed: " .. tostring(err))
			end
			return fn()
		end)
		if ok and type(lib) == "table" and type(lib.CreateWindow) == "function" then
			return lib
		end
		warn("[WindUIHub] Failed loading from " .. url .. ": " .. tostring(lib))
	end
	return nil
end

local function safeSetToggle(el, val)
	if el and type(el.Set) == "function" and el.Value ~= val then
		pcall(function()
			el:Set(val, false)
		end)
	end
end

local function safeSetDropdown(el, val)
	if el and type(el.Select) == "function" and el.Value ~= val then
		pcall(function()
			el:Select(val)
		end)
	end
end

local function safeSetParagraph(el, title, desc)
	if not el then
		return
	end
	if title and type(el.SetTitle) == "function" then
		pcall(function()
			el:SetTitle(title)
		end)
	end
	if desc and type(el.SetDesc) == "function" then
		pcall(function()
			el:SetDesc(desc)
		end)
	end
end

function WindUIHub.tryCreate(opts)
	local WindUI = loadWindUILibrary()
	if not WindUI then
		return nil, "WindUI load failed"
	end

	local orch = opts.orchestrator
	local mods = opts.modules or {}
	local onSwitchBuiltin = opts.onSwitchBuiltin

	local initialTheme = (orch and type(orch.windTheme) == "string" and orch.windTheme) or "Dark"
	local validTheme = false
	for _, name in ipairs(WINDUI_THEMES) do
		if name == initialTheme then
			validTheme = true
			break
		end
	end
	if not validTheme then
		initialTheme = "Dark"
	end

	local okWin, window = pcall(function()
		return WindUI:CreateWindow({
			Title = (opts and opts.title) or "Auto Hub v4.1",
			Author = "Destroy Planets for Powers",
			Icon = "zap",
			Folder = "RobloxAutoHub_DPfP",
			Size = UDim2.fromOffset(600, 440),
			NewElements = true,
			Transparent = true,
			Theme = initialTheme,
			HideSearchBar = false,
			Topbar = {
				Height = 44,
				ButtonsType = "Mac",
			},
			OpenButton = {
				Title = "Auto Hub v4.1",
				Icon = "zap",
				CornerRadius = UDim.new(1, 0),
				StrokeThickness = 2,
				Enabled = false,
				Draggable = true,
				OnlyMobile = false,
				Color = ColorSequence.new(
					Color3.fromHex("#38BDF8"),
					Color3.fromHex("#A855F7")
				),
			},
		})
	end)

	if not okWin or not window then
		return nil, "WindUI:CreateWindow failed: " .. tostring(window)
	end

	pcall(function()
		window:SetToggleKey((opts and opts.toggleKey) or Enum.KeyCode.F6)
		-- Replace WindUI's destructive Close (which destroys the whole GUI) with a safe Hide/Minimize X button!
		window:DisableTopbarButtons({ "Close" })
		window:CreateTopbarButton("Hide", "x", function()
			pcall(function()
				window:Close()
			end)
		end, 999, nil, Color3.fromHex("#EF4444"))
	end)

	local self = setmetatable({
		WindUI = WindUI,
		window = window,
		orch = orch,
		mods = mods,
		onSwitchBuiltin = onSwitchBuiltin,
		syncing = false,
		running = true,
		transparent = true,
		refreshers = {},
		connections = {},
		tickerThread = nil,
		raidTag = nil,
		candyTag = nil,
		dockGui = nil,
		dockBadge = nil,
	}, WindUIHub)

	-- Persistent Top-Right Floating Toggle Pill (works on BOTH PC & Mobile — never disappears when minimized!)
	pcall(function()
		local pg = LocalPlayer:WaitForChild("PlayerGui")
		local oldDock = pg:FindFirstChild("RobloxAutoHubDockGui")
		if oldDock then
			oldDock:Destroy()
		end
		local dockGui = Utils.make("ScreenGui", {
			Name = "RobloxAutoHubDockGui",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = 110,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}, pg)
		local openBtn = Utils.make("TextButton", {
			Name = "ToggleHubBtn",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -86, 0, 12),
			Size = UDim2.fromOffset(136, 36),
			BackgroundColor3 = Color3.fromRGB(20, 24, 34),
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			Text = "⚡ Auto Hub",
			TextSize = 13,
			TextColor3 = Color3.fromRGB(248, 250, 252),
		}, dockGui)
		Utils.make("UICorner", { CornerRadius = UDim.new(0, 10) }, openBtn)
		Utils.make("UIStroke", { Color = Color3.fromRGB(56, 189, 248), Thickness = 1.6 }, openBtn)

		local badge = Utils.make("TextLabel", {
			Name = "Badge",
			Visible = false,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 5, 0, -6),
			Size = UDim2.fromOffset(46, 17),
			BackgroundColor3 = Color3.fromRGB(34, 197, 94),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			Text = "0 ON",
			TextSize = 10,
			TextColor3 = Color3.fromRGB(255, 255, 255),
			ZIndex = 5,
		}, openBtn)
		Utils.make("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)

		table.insert(self.connections, openBtn.Activated:Connect(function()
			pcall(function()
				self.window:Toggle()
			end)
		end))
		self.dockGui = dockGui
		self.dockBadge = badge
	end)

	-- Live Raid & Candy Topbar Tags
	pcall(function()
		self.raidTag = window:Tag({
			Title = "Raid --:--",
			Icon = "flame",
			Color = Color3.fromHex("#F59E0B"),
			Border = true,
		})
		self.candyTag = window:Tag({
			Title = "Candy --:--",
			Icon = "sparkles",
			Color = Color3.fromHex("#EC4899"),
			Border = true,
		})
	end)

	-- Mount Settings Header shortcut button so clicking inside Game Settings opens WindUI too
	local function mountSettingsShortcut()
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		local settingsGui = pg and pg:FindFirstChild("Settings")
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
		local btn = Utils.make("TextButton", {
			Name = "AutoHubHeaderBtn",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -86, 0.5, 0),
			Size = UDim2.fromOffset(204, 54),
			BackgroundColor3 = Color3.fromRGB(30, 41, 59),
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			Text = "⚡ Auto Hub v4.1",
			TextSize = 22,
			TextColor3 = Color3.fromRGB(248, 250, 252),
			ZIndex = 9,
		}, sHeader)
		Utils.make("UICorner", { CornerRadius = UDim.new(0, 10) }, btn)
		Utils.make("UIStroke", { Color = Color3.fromRGB(56, 189, 248), Thickness = 2 }, btn)
		self.settingsBtn = btn
		table.insert(self.connections, btn.Activated:Connect(function()
			local ps = LocalPlayer:FindFirstChild("PlayerScripts")
			local toggleSettings = ps and ps:FindFirstChild("ToggleSettings")
			if toggleSettings and toggleSettings:IsA("BindableEvent") then
				toggleSettings:Fire()
			elseif settingsGui and settingsGui:IsA("ScreenGui") then
				settingsGui.Enabled = false
			end
			pcall(function()
				self.window:Open()
			end)
		end))
	end
	pcall(mountSettingsShortcut)

	local okBuild, buildErr = pcall(function()
		self:buildAllTabs()
	end)
	if not okBuild then
		warn("[WindUIHub] Failed building tabs: " .. tostring(buildErr))
		self:destroy()
		return nil, "WindUI tab build failed: " .. tostring(buildErr)
	end

	pcall(function()
		window:SelectTab(1)
	end)

	self.tickerThread = task.spawn(function()
		while self.running do
			self:refresh()
			task.wait(1.0)
		end
	end)

	return self, nil
end

function WindUIHub:notify(title, content, icon, duration)
	pcall(function()
		self.WindUI:Notify({
			Title = title or "Auto Hub v4.1",
			Content = content or "",
			Icon = icon or "zap",
			Duration = duration or 3,
		})
	end)
end

function WindUIHub:buildAllTabs()
	local window = self.window
	local orch = self.orch
	local mods = self.mods

	local dashboard = mods.dashboard
	local combat = mods.combat
	local train = mods.train
	local economy = mods.economy
	local events = mods.events
	local roll = mods.roll
	local rank = mods.rank
	local skip = mods.skip

	-- Sidebar Sections
	local secOverview = window:Section({ Title = "Overview", Icon = "layout-dashboard", Opened = true })
	local secAuto = window:Section({ Title = "Automation", Icon = "bot", Opened = true })
	local secProg = window:Section({ Title = "Progression & UI", Icon = "sparkles", Opened = true })

	-- =========================================================================
	-- 1. HOME (DASHBOARD)
	-- =========================================================================
	local homeTab = secOverview:Tab({ Title = "Home", Icon = "home" })

	local homeStats = homeTab:Paragraph({
		Title = "Live Telemetry",
		Desc = "กำลังโหลดข้อมูลเกม...",
	})

	local goalCard = homeTab:Paragraph({
		Title = "🎯 Goal: กำลังคำนวณเป้าหมาย...",
		Desc = "กำลังตรวจสอบ Rank / ดาวถัดไป / กระสอบ / Mastery...",
	})

	local goalBar = nil
	pcall(function()
		if type(homeTab.ProgressBar) == "function" then
			goalBar = homeTab:ProgressBar({
				Title = "ความคืบหน้าเป้าหมายปัจจุบัน (Goal Progress)",
				Desc = "0%",
				Value = { Min = 0, Max = 100, Default = 0 },
				ShowValue = true,
			})
		end
	end)

	local autopilotTgl = homeTab:Toggle({
		Title = "Full Autopilot (ครบวงจร)",
		Desc = "เปิด/ปิดระบบอัตโนมัติทั้งหมดตาม Stage Preset ที่เลือก (Raid > Candy > Roll > Combat > Train)",
		Value = orch.autopilotEnabled == true,
		Callback = function(v)
			if self.syncing then
				return
			end
			orch:setAutopilot(v)
			self:notify(
				"Full Autopilot",
				v and ("เปิดทำงานครบวงจรแล้ว (" .. tostring(orch.activePreset) .. ")") or "ปิด Full Autopilot ทั้งหมดแล้ว",
				v and "play" or "square"
			)
			self:refresh()
		end,
	})

	local presetDd = homeTab:Dropdown({
		Title = "Stage Preset (โปรไฟล์ช่วงเกม)",
		Desc = "เลือกช่วงเกมเพื่อตั้งค่าทุกโมดูลและเปิด Autopilot ทันที",
		Values = { "Early (G1-2)", "Mid (G3-7)", "Endgame (G8+)" },
		Value = PRESET_LABELS[orch.activePreset] or "Mid (G3-7)",
		Callback = function(selected)
			if self.syncing then
				return
			end
			local presetId = LABEL_TO_PRESET[selected]
			if presetId then
				orch:applyPreset(presetId)
				orch.autopilotEnabled = true
				self:notify("Stage Preset", "เปิดใช้โปรไฟล์ " .. tostring(selected) .. " เรียบร้อย", "layers")
				self:refresh()
			end
		end,
	})

	local strategyDd = homeTab:Dropdown({
		Title = "Farm Strategy (สมดุลตีดาว vs ซ้อมหมัด)",
		Desc = "Smart: ซื้อกระสอบใบคู่ (×2.3) ทันที + เทียบเวลา Break-Even เมื่อข้ามกำแพง ×30",
		Values = {
			"Smart (Pair-Bag + Break-Even)",
			"Planet First (เน้นตีดาว)",
			"Train First (เน้นหมัด ≥80%)",
		},
		Value = STRATEGY_LABELS[orch.farmStrategy or "Smart"] or "Smart (Pair-Bag + Break-Even)",
		Callback = function(selected)
			if self.syncing then
				return
			end
			local stratId = LABEL_TO_STRATEGY[selected]
			if stratId then
				orch.farmStrategy = stratId
				self:notify("Farm Strategy", "เปลี่ยนกลยุทธ์เป็น " .. tostring(selected), "scale", 3)
				self:refresh()
			end
		end,
	})

	local afkTgl = homeTab:Toggle({
		Title = "Anti-AFK",
		Desc = "กันหลุดออกเกมอัตโนมัติเมื่อเปิดบอทยาว",
		Value = orch.antiAfkEnabled == true,
		Callback = function(v)
			if self.syncing then
				return
			end
			orch.antiAfkEnabled = v
			self:refresh()
		end,
	})

	local stoneTgl = homeTab:Toggle({
		Title = "Dynamic Stone Swap (สลับหินอัตโนมัติ)",
		Desc = "ซ้อมใส่ Heavy · ตีดาวใส่ Magnet · เปิดหีบ Raid ใส่ Lucky",
		Value = orch.dynamicStoneSwap == true,
		Callback = function(v)
			if self.syncing then
				return
			end
			orch.dynamicStoneSwap = v
			self:refresh()
		end,
	})

	homeTab:Button({
		Title = "Redeem All Codes (ใส่โค้ดฟรีทั้งหมด)",
		Desc = "ลองใส่โค้ดทั้งหมดในเกมให้อัตโนมัติในคลิกเดียว",
		Icon = "gift",
		Callback = function()
			task.spawn(function()
				if economy and economy.redeemAllCodes then
					self:notify("Codes", "กำลังใส่โค้ดทั้งหมด...", "gift", 2)
					local count = economy:redeemAllCodes()
					self:notify("Codes", string.format("ลองใส่โค้ดครบแล้ว (สำเร็จ %d โค้ด)", count), "check-circle", 4)
					self:refresh()
				end
			end)
		end,
	})

	homeTab:Button({
		Title = "Save Config (บันทึกการตั้งค่า)",
		Desc = "บันทึก Preset, สวิตช์ทุกแท็บ และธีมลงไฟล์ของ Executor",
		Icon = "save",
		Callback = function()
			local ok = Utils.saveConfig(orch:exportConfig())
			self:notify("Config", ok and "บันทึกการตั้งค่าลงไฟล์สำเร็จ ✓" or "Executor ไม่รองรับ writefile", ok and "check" or "alert-triangle")
		end,
	})

	homeTab:Button({
		Title = "Load Config (โหลดการตั้งค่าที่บันทึกไว้)",
		Desc = "กู้คืนการตั้งค่าและธีมจากไฟล์ที่บันทึกไว้",
		Icon = "folder-open",
		Callback = function()
			local loaded = Utils.loadConfig()
			if loaded and orch:importConfig(loaded) then
				if type(orch.windTheme) == "string" then
					pcall(function()
						self.WindUI:SetTheme(orch.windTheme)
					end)
				end
				self:notify("Config", "โหลดการตั้งค่าสำเร็จ ✓", "check")
				self:refresh()
			else
				self:notify("Config", "ไม่พบไฟล์ Config ที่บันทึกไว้", "alert-triangle")
			end
		end,
	})

	table.insert(self.refreshers, function()
		local cleared, total = orch:getPlanetProgress()
		local curPid = orch:getCurrentPlanetId() or "-"
		local wId, hasM, curM, capM = orch:getEquippedMasteryInfo()
		local mTxt = hasM and string.format("%s M%d/%d", wId, curM, capM) or wId
		local snap = orch:getGoalSnapshot()

		local titleTxt = string.format("%s (%d/%d) · Rank %d · %s", curPid, cleared, total, orch:getRank(), mTxt)
		local descTxt = string.format(
			"Power: %s  |  Ore: %s  |  Shards: %s  |  Candy: %s\nReactor Lv.%d/9  |  Ship Lv.%d/5  |  Active: %s",
			Utils.fmtNum(orch:getPower()),
			Utils.fmtNum(orch:getOre()),
			Utils.fmtNum(orch:getShards()),
			Utils.fmtNum(orch:getCandy()),
			orch:getReactorLevel(),
			orch:getShipLevel(),
			tostring(orch:getOwnerLabel())
		)
		safeSetParagraph(homeStats, titleTxt, descTxt)
		safeSetParagraph(goalCard, "🎯 Goal: " .. snap.activeLabel, snap.detailText)
		if goalBar then
			pcall(function()
				goalBar:Set(math.floor(snap.pct + 0.5))
				if type(goalBar.SetDesc) == "function" then
					goalBar:SetDesc(snap.activeLabel)
				end
			end)
		end

		safeSetToggle(autopilotTgl, orch.autopilotEnabled == true)
		safeSetDropdown(presetDd, PRESET_LABELS[orch.activePreset] or "Mid (G3-7)")
		safeSetDropdown(strategyDd, STRATEGY_LABELS[orch.farmStrategy or "Smart"] or "Smart (Pair-Bag + Break-Even)")
		safeSetToggle(afkTgl, orch.antiAfkEnabled == true)
		safeSetToggle(stoneTgl, orch.dynamicStoneSwap == true)
		if dashboard then
			dashboard.toastText = snap.activeLabel
		end
	end)

	-- =========================================================================
	-- 2. COMBAT & PLANETS
	-- =========================================================================
	if combat then
		local combatTab = secAuto:Tab({ Title = "Combat", Icon = "swords" })

		local combatInfo = combatTab:Paragraph({
			Title = "Combat Status",
			Desc = combat.statusText or "Idle",
		})

		local combatMain = combatTab:Toggle({
			Title = "Auto Combat & Planets",
			Desc = "บินเข้าตีดาวด้วย Raycast + กดสกิลครบทุกช่องตามเลเวลปลด (ไม่เปลี่ยนอาวุธที่ถือเอง)",
			Value = combat.config.ENABLED == true,
			Callback = function(v)
				if self.syncing then return end
				combat:setEnabled(v)
			end,
		})

		local modeDd = combatTab:Dropdown({
			Title = "โหมดการเลือกดาว (Travel Mode)",
			Desc = "Push = ลุยปลดดาวใหม่ · Farm = ฟาร์มดาวที่ไหว · Stay = ตีดาวปัจจุบัน",
			Values = { "Push", "Farm", "Stay" },
			Value = combat.config.TRAVEL_MODE or "Push",
			Callback = function(v)
				if self.syncing then return end
				combat.config.TRAVEL_MODE = v
				self:refresh()
			end,
		})

		local travelTgl = combatTab:Toggle({
			Title = "วาร์ปดาวอัตโนมัติ (Auto Travel)",
			Value = combat.config.AUTO_TRAVEL == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_TRAVEL = v end,
		})
		local skillTgl = combatTab:Toggle({
			Title = "กดสกิลอัจฉริยะ (Auto Skills)",
			Desc = "ยิงสกิลทุกช่องที่ปลดแล้วตามลำดับ (รวมท่าแรงสุด + M1)",
			Value = combat.config.AUTO_SKILLS == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_SKILLS = v end,
		})
		local masteryTgl = combatTab:Toggle({
			Title = "ฟาร์ม Mastery 10 อัตโนมัติ (ลูปถอย 2 ขั้น)",
			Desc = "ถ้าอาวุธที่ถือ Mastery < 10 จะวนดาวถอย 2 ขั้น 6 ดวงจนเต็ม 10 ก่อน",
			Value = combat.config.AUTO_MASTERY_FARM == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_MASTERY_FARM = v end,
		})
		local goalTgl = combatTab:Toggle({
			Title = "แยกซ้อมหมัด / ตีดาวอัตโนมัติ (Smart Goal)",
			Desc = "ถ้าหมัดยังไม่ถึงเกณฑ์ปลดดาวถัดไป จะสลับไปซ้อมหมัดให้อัตโนมัติ",
			Value = combat.config.SMART_GOAL == true,
			Callback = function(v) if self.syncing then return end combat.config.SMART_GOAL = v end,
		})
		local combatStrategyDd = combatTab:Dropdown({
			Title = "Farm Strategy (สมดุลตีดาว vs ซ้อมหมัด)",
			Desc = "ซิงก์กับหน้า Home — เลือก Smart เพื่อเร็วที่สุดอัตโนมัติ",
			Values = {
				"Smart (Pair-Bag + Break-Even)",
				"Planet First (เน้นตีดาว)",
				"Train First (เน้นหมัด ≥80%)",
			},
			Value = STRATEGY_LABELS[orch.farmStrategy or "Smart"] or "Smart (Pair-Bag + Break-Even)",
			Callback = function(selected)
				if self.syncing then return end
				local stratId = LABEL_TO_STRATEGY[selected]
				if stratId then
					orch.farmStrategy = stratId
					self:refresh()
				end
			end,
		})
		local bagOreTgl = combatTab:Toggle({
			Title = "ช่วยฟาร์มดาวเก็บ Ore ซื้อกระสอบ (Auto Bag Ore)",
			Desc = "โหมด Smart: ซื้อกระสอบใบคู่ทันที + คำนวณ Break-Even อัตโนมัติ",
			Value = combat.config.AUTO_BAG_ORE == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_BAG_ORE = v end,
		})
		local dashTgl = combatTab:Toggle({
			Title = "Auto Dash Punch",
			Value = combat.config.AUTO_DASH_PUNCH == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_DASH_PUNCH = v end,
		})
		local artTgl = combatTab:Toggle({
			Title = "ปืนใหญ่ยาน / Turret (Auto Artillery)",
			Value = combat.config.AUTO_ARTILLERY == true,
			Callback = function(v) if self.syncing then return end combat.config.AUTO_ARTILLERY = v end,
		})

		combatTab:Button({
			Title = "กลับยานตอนนี้ (Return to Ship)",
			Icon = "rocket",
			Callback = function()
				Utils.returnToMyShip()
				self:notify("Combat", "วาร์ปกลับยานแล้ว", "rocket", 2)
			end,
		})

		table.insert(self.refreshers, function()
			local desired = combat:getDesiredPlanet()
			local dName = desired and tostring(desired.Name or desired.Id) or "-"
			local wId, hasM, curM, capM = orch:getEquippedMasteryInfo()
			local wLv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_" .. tostring(wId))) or 1
			local mTxt = hasM and string.format("M%d/%d", curM, capM) or "NoM"
			safeSetParagraph(
				combatInfo,
				string.format("Target: %s · %s Lv%d (%s)", dName, wId, wLv, mTxt),
				string.format("Last Skill: %s\nStatus: %s", tostring(combat.lastSkillCast), tostring(combat.statusText))
			)
			safeSetToggle(combatMain, combat.config.ENABLED == true)
			safeSetDropdown(modeDd, combat.config.TRAVEL_MODE or "Push")
			safeSetToggle(travelTgl, combat.config.AUTO_TRAVEL == true)
			safeSetToggle(skillTgl, combat.config.AUTO_SKILLS == true)
			safeSetToggle(masteryTgl, combat.config.AUTO_MASTERY_FARM == true)
			safeSetToggle(goalTgl, combat.config.SMART_GOAL == true)
			safeSetDropdown(combatStrategyDd, STRATEGY_LABELS[orch.farmStrategy or "Smart"] or "Smart (Pair-Bag + Break-Even)")
			safeSetToggle(bagOreTgl, combat.config.AUTO_BAG_ORE == true)
			safeSetToggle(dashTgl, combat.config.AUTO_DASH_PUNCH == true)
			safeSetToggle(artTgl, combat.config.AUTO_ARTILLERY == true)
		end)
	end

	-- =========================================================================
	-- 3. AUTO TRAIN
	-- =========================================================================
	if train then
		local trainTab = secAuto:Tab({ Title = "Train", Icon = "dumbbell" })

		local trainInfo = trainTab:Paragraph({
			Title = "Punch Bag Status",
			Desc = train.statusText or "Idle",
		})

		local trainMain = trainTab:Toggle({
			Title = "Auto Train (ซ้อมหมัดอัตโนมัติ)",
			Desc = "เดินไปกระสอบทรายและซ้อมผ่าน TrainClient จริง + หลีกทางให้ Raid/Candy/Combat เอง",
			Value = train.config.ENABLED == true,
			Callback = function(v) if self.syncing then return end train:setEnabled(v) end,
		})
		local boostTgl = trainTab:Toggle({
			Title = "เก็บ Boost ซ้อมอัตโนมัติ",
			Value = train.config.AUTO_CLAIM_BOOST == true,
			Callback = function(v) if self.syncing then return end train.config.AUTO_CLAIM_BOOST = v end,
		})
		local bagTgl = trainTab:Toggle({
			Title = "ซื้อ & สวมกระสอบทรายที่ดีที่สุดอัตโนมัติ",
			Value = train.config.AUTO_UPGRADE_BAG == true,
			Callback = function(v) if self.syncing then return end train.config.AUTO_UPGRADE_BAG = v end,
		})

		trainTab:Button({
			Title = "เดินไปกระสอบทรายตอนนี้",
			Icon = "footprints",
			Callback = function()
				task.spawn(function()
					local bag, base = train:findMyPunchBag()
					local ts = Utils.getRemote("TrainStart")
					if bag and base and train:walkToBag(base) and ts then
						pcall(function()
							ts:FireServer(bag)
						end)
					end
				end)
			end,
		})

		trainTab:Button({
			Title = "หยุดซ้อมทันที",
			Icon = "square",
			Callback = function()
				train:setEnabled(false)
				train:stopTrainingNow()
				self:refresh()
			end,
		})

		table.insert(self.refreshers, function()
			local tier = tonumber(LocalPlayer:GetAttribute("BarTier")) or 1
			local trainConfig = Utils.getShared("TrainConfig")
			local bars = trainConfig and trainConfig.Bars
			local bar = bars and bars[math.clamp(tier, 1, #bars)]
			local barName = bar and tostring(bar.Name) or ("Tier " .. tostring(tier))
			local pwrRep = (bar and bar.PowerPerRep) and Utils.fmtNum(bar.PowerPerRep) or "?"
			safeSetParagraph(
				trainInfo,
				string.format("Bag #%d · %s (+%s/rep)", tier, barName, pwrRep),
				string.format("Ore: %s\nStatus: %s", Utils.fmtNum(orch:getOre()), tostring(train.statusText))
			)
			safeSetToggle(trainMain, train.config.ENABLED == true)
			safeSetToggle(boostTgl, train.config.AUTO_CLAIM_BOOST == true)
			safeSetToggle(bagTgl, train.config.AUTO_UPGRADE_BAG == true)
		end)
	end

	-- =========================================================================
	-- 4. EVENTS (RAID & CANDY)
	-- =========================================================================
	if events then
		local eventsTab = secAuto:Tab({ Title = "Events", Icon = "flame" })

		local eventsInfo = eventsTab:Paragraph({
			Title = "Raid (:00) & Candy (:15)",
			Desc = events.statusText or "Waiting...",
		})

		local raidTgl = eventsTab:Toggle({
			Title = "Auto Raid Boss (:00)",
			Desc = "ตี Shield Drone → ตีบอส Raid อัตโนมัติเมื่อถึงต้นชั่วโมง",
			Value = events.config.AUTO_RAID == true,
			Callback = function(v)
				if self.syncing then return end
				events.config.AUTO_RAID = v
				if not v then orch:release("Raid") end
			end,
		})
		local candyTgl = eventsTab:Toggle({
			Title = "Auto Candy Crash (:15 · ลูปถอย 2 ขั้น)",
			Desc = "วนฟาร์มดาวถอยลง 2 ขั้น 6 ดวงติดกัน (เช่น 8→7→6→5→4→3) พอเกิดใหม่ 10s พอดี",
			Value = events.config.AUTO_CANDY == true,
			Callback = function(v)
				if self.syncing then return end
				events.config.AUTO_CANDY = v
				if not v then orch:release("CandyCrash") end
			end,
		})
		local chestTgl = eventsTab:Toggle({
			Title = "เปิดหีบ Raid Chest อัตโนมัติ (+Lucky Stone)",
			Value = events.config.AUTO_RAID_CHEST == true,
			Callback = function(v) if self.syncing then return end events.config.AUTO_RAID_CHEST = v end,
		})

		table.insert(self.refreshers, function()
			local rOn, rSec = orch:getRaidCountdown()
			local cOn, cSec = orch:getCandyCountdown()
			safeSetParagraph(
				eventsInfo,
				string.format(
					"Raid: %s  |  Candy: %s",
					rOn and ("ACTIVE " .. Utils.fmtTime(rSec)) or Utils.fmtTime(rSec),
					cOn and ("ACTIVE " .. Utils.fmtTime(cSec)) or Utils.fmtTime(cSec)
				),
				string.format("%s\nStatus: %s", tostring(events:getGearSummary()), tostring(events.statusText))
			)
			safeSetToggle(raidTgl, events.config.AUTO_RAID == true)
			safeSetToggle(candyTgl, events.config.AUTO_CANDY == true)
			safeSetToggle(chestTgl, events.config.AUTO_RAID_CHEST == true)
		end)
	end

	-- =========================================================================
	-- 5. ECONOMY & UPGRADE TREE
	-- =========================================================================
	if economy then
		local econTab = secAuto:Tab({ Title = "Economy", Icon = "coins" })

		local econInfo = econTab:Paragraph({
			Title = "Economy & ROI Tree",
			Desc = economy.statusText or "Idle",
		})

		local econMain = econTab:Toggle({
			Title = "Auto Economy & Upgrade Tree",
			Desc = "รับเควสครบทุกกล่อง + Achievements + ของรายวัน + อัป Tree ตามลำดับ ROI",
			Value = economy.config.ENABLED == true,
			Callback = function(v) if self.syncing then return end economy:setEnabled(v) end,
		})
		local qTgl = econTab:Toggle({
			Title = "เก็บเควสทั้งหมดอัตโนมัติ (Full Quest Drain)",
			Value = economy.config.AUTO_QUESTS == true,
			Callback = function(v) if self.syncing then return end economy.config.AUTO_QUESTS = v end,
		})
		local aTgl = econTab:Toggle({
			Title = "เก็บ Achievement อัตโนมัติ",
			Value = economy.config.AUTO_ACHIEVEMENTS == true,
			Callback = function(v) if self.syncing then return end economy.config.AUTO_ACHIEVEMENTS = v end,
		})
		local rwTgl = econTab:Toggle({
			Title = "เก็บ Daily / Playtime / Group Rewards",
			Value = economy.config.AUTO_REWARDS == true,
			Callback = function(v) if self.syncing then return end economy.config.AUTO_REWARDS = v end,
		})
		local trTgl = econTab:Toggle({
			Title = "อัป Upgrade Tree (ROI Priority)",
			Desc = "Finder → Attack/Crit/Echo/CD → Cannon → Weapons → Mastery",
			Value = economy.config.AUTO_UPGRADE_TREE == true,
			Callback = function(v) if self.syncing then return end economy.config.AUTO_UPGRADE_TREE = v end,
		})
		local shTgl = econTab:Toggle({
			Title = "อัปเกรดยาน Lv.1–5 อัตโนมัติ",
			Value = economy.config.AUTO_SHIP_UPGRADE == true,
			Callback = function(v) if self.syncing then return end economy.config.AUTO_SHIP_UPGRADE = v end,
		})

		econTab:Button({
			Title = "ใส่โค้ดฟรีทั้งหมดตอนนี้",
			Icon = "gift",
			Callback = function()
				task.spawn(function()
					economy:setStatus("กำลังใส่โค้ดทั้งหมด...")
					local n = economy:redeemAllCodes()
					economy:setStatus(string.format("ใส่โค้ดครบแล้ว (สำเร็จ %d โค้ด)", n))
					self:notify("Economy", string.format("ลองใส่โค้ดครบแล้ว (สำเร็จ %d โค้ด)", n), "gift")
				end)
			end,
		})

		table.insert(self.refreshers, function()
			local nextId, cost = economy:getNextOptimalUpgrade()
			local nextTxt = nextId and string.format("%s (%d)", nextId, cost or 0) or "MAX"
			safeSetParagraph(
				econInfo,
				string.format("Shards: %s · Ship Lv.%d/5", Utils.fmtNum(orch:getShards()), orch:getShipLevel()),
				string.format("Next Tree: %s\nStatus: %s", nextTxt, tostring(economy.statusText))
			)
			safeSetToggle(econMain, economy.config.ENABLED == true)
			safeSetToggle(qTgl, economy.config.AUTO_QUESTS == true)
			safeSetToggle(aTgl, economy.config.AUTO_ACHIEVEMENTS == true)
			safeSetToggle(rwTgl, economy.config.AUTO_REWARDS == true)
			safeSetToggle(trTgl, economy.config.AUTO_UPGRADE_TREE == true)
			safeSetToggle(shTgl, economy.config.AUTO_SHIP_UPGRADE == true)
		end)
	end

	-- =========================================================================
	-- 6. ROLL & TRAIT SNIPER
	-- =========================================================================
	if roll then
		local rollTab = secProg:Tab({ Title = "Roll & Trait", Icon = "dice-5" })

		local rollInfo = rollTab:Paragraph({
			Title = "Core Reactor & Trait",
			Desc = roll.statusText or "Idle",
		})

		local rollMain = rollTab:Toggle({
			Title = "Auto Roll Collect (เก็บผลสุ่ม Core Reactor)",
			Value = roll.config.ENABLED == true,
			Callback = function(v) if self.syncing then return end roll:setEnabled(v) end,
		})
		local traitTgl = rollTab:Toggle({
			Title = "Smart Trait Sniper",
			Desc = "สุ่ม Trait อัตโนมัติและหยุดทันทีเมื่อได้ Band เป้าหมาย",
			Value = roll.config.AUTO_TRAIT_ROLL == true,
			Callback = function(v) if self.syncing then return end roll.config.AUTO_TRAIT_ROLL = v end,
		})
		local bandDd = rollTab:Dropdown({
			Title = "หยุดสุ่ม Trait เมื่อเจอ",
			Values = { "Band 4 (Top)", "Band 3+" },
			Value = (roll.config.TRAIT_STOP_BAND == 4) and "Band 4 (Top)" or "Band 3+",
			Callback = function(v)
				if self.syncing then return end
				roll.config.TRAIT_STOP_BAND = (v == "Band 4 (Top)") and 4 or 3
			end,
		})

		rollTab:Button({
			Title = "เก็บผลสุ่ม Core Reactor ตอนนี้",
			Icon = "sparkles",
			Callback = function()
				task.spawn(function()
					roll:collectNow()
				end)
			end,
		})

		table.insert(self.refreshers, function()
			local lv = orch:getReactorLevel()
			local resId = LocalPlayer:GetAttribute("RollResult")
			local resName = "-"
			if typeof(resId) == "string" and #resId > 0 then
				local weaponMenu = Utils.getShared("WeaponMenu")
				local entry = weaponMenu and weaponMenu.ById and weaponMenu.ById[resId]
				resName = (entry and entry.Name) and tostring(entry.Name) or resId
			end
			local _, curBand, curTrait = roll:getCurrentTrait()
			local rerolls = roll:getTraitRerolls()
			safeSetParagraph(
				rollInfo,
				string.format("Reactor Lv.%d/9 · State: %s · Last: %s", lv, tostring(LocalPlayer:GetAttribute("RollState") or "Idle"), resName),
				string.format("Trait: %s (Band %d) · Rerolls: %d · %s\nStatus: %s", curTrait, curBand, rerolls, roll:getPitySummary(), tostring(roll.statusText))
			)
			safeSetToggle(rollMain, roll.config.ENABLED == true)
			safeSetToggle(traitTgl, roll.config.AUTO_TRAIT_ROLL == true)
			safeSetDropdown(bandDd, (roll.config.TRAIT_STOP_BAND == 4) and "Band 4 (Top)" or "Band 3+")
		end)
	end

	-- =========================================================================
	-- 7. RANK UP (WITH REAL WINDUI PROGRESS BAR)
	-- =========================================================================
	if rank then
		local rankTab = secProg:Tab({ Title = "Rank Up", Icon = "arrow-up-circle" })

		local rankInfo = rankTab:Paragraph({
			Title = "Rank Progress",
			Desc = rank.statusText or "Idle",
		})

		local rankBar = nil
		pcall(function()
			if type(rankTab.ProgressBar) == "function" then
				rankBar = rankTab:ProgressBar({
					Title = "Next Rank Progress",
					Desc = "0 / 0",
					Value = { Min = 0, Max = 100, Default = 0 },
					ShowValue = true,
				})
			end
		end)

		local rankMain = rankTab:Toggle({
			Title = "Auto Rank Up (Rebirth อัตโนมัติ)",
			Desc = "เลื่อน Rank ทันทีเมื่อ Power ถึงเกณฑ์ของ RebirthConfig (คูณทั้ง Power & Ore ถาวร)",
			Value = rank.config.ENABLED == true,
			Callback = function(v) if self.syncing then return end rank:setEnabled(v) end,
		})

		rankTab:Button({
			Title = "Rank Up ตอนนี้",
			Icon = "chevrons-up",
			Callback = function()
				task.spawn(function()
					rank:tryRankUp(true)
				end)
			end,
		})

		table.insert(self.refreshers, function()
			local curRank, nextReq, mult, nextMult, rankName = rank:getRankInfo()
			local power = orch:getPower()
			if nextReq then
				local pct = math.clamp((power / math.max(1, nextReq)) * 100, 0, 100)
				safeSetParagraph(
					rankInfo,
					string.format("Rank %d · %s (x%.2f → x%.2f)", curRank, rankName, mult, nextMult),
					string.format("Power: %s / %s (%.0f%%)\nStatus: %s", Utils.fmtNum(power), Utils.fmtNum(nextReq), pct, tostring(rank.statusText))
				)
				if rankBar then
					pcall(function()
						rankBar:Set(math.floor(pct + 0.5))
						if type(rankBar.SetDesc) == "function" then
							rankBar:SetDesc(string.format("%s / %s", Utils.fmtNum(power), Utils.fmtNum(nextReq)))
						end
					end)
				end
			else
				safeSetParagraph(
					rankInfo,
					string.format("Rank %d · %s (x%.2f · MAX)", curRank, rankName, mult),
					"Status: " .. tostring(rank.statusText)
				)
				if rankBar then
					pcall(function()
						rankBar:Set(100)
						if type(rankBar.SetDesc) == "function" then
							rankBar:SetDesc("MAX RANK")
						end
					end)
				end
			end
			safeSetToggle(rankMain, rank.config.ENABLED == true)
		end)
	end

	-- =========================================================================
	-- 8. AUTO SKIP & WINDUI APPEARANCE
	-- =========================================================================
	local skipTab = secProg:Tab({ Title = "Skip & UI", Icon = "settings" })

	if skip then
		local skipInfo = skipTab:Paragraph({
			Title = "Auto Skip Status",
			Desc = skip.statusText or "Active",
		})

		local skipMain = skipTab:Toggle({
			Title = "Auto Skip (ข้ามทุกอย่างอัตโนมัติ)",
			Value = skip.config.ENABLED == true,
			Callback = function(v) if self.syncing then return end skip:setEnabled(v) end,
		})
		local cutTgl = skipTab:Toggle({
			Title = "Skip คัตซีนวาร์ปดาว & สุ่มอาวุธ",
			Value = skip.config.SKIP_CUTSCENES == true,
			Callback = function(v) if self.syncing then return end skip.config.SKIP_CUTSCENES = v end,
		})
		local popTgl = skipTab:Toggle({
			Title = "ปิด Popup เตือน/ปลดล็อกอัตโนมัติ",
			Value = skip.config.SKIP_POPUPS == true,
			Callback = function(v) if self.syncing then return end skip.config.SKIP_POPUPS = v end,
		})
		local rollScrTgl = skipTab:Toggle({
			Title = "ซ่อนหน้า RollScreen อัตโนมัติ",
			Value = skip.config.SKIP_ROLL_SCREEN == true,
			Callback = function(v) if self.syncing then return end skip.config.SKIP_ROLL_SCREEN = v end,
		})
		local fastTgl = skipTab:Toggle({
			Title = "FastMode + ปิด VFX / Screen Shake",
			Value = skip.config.FAST_MODE == true,
			Callback = function(v)
				if self.syncing then return end
				skip.config.FAST_MODE = v
				if v then skip:applyFastSettings() end
			end,
		})

		skipTab:Button({
			Title = "ตั้งค่า FastMode + TraitSkip ทั้งหมดตอนนี้",
			Icon = "zap",
			Callback = function()
				task.spawn(function()
					skip:applyFastSettings()
					local stopBand = (roll and roll.config and roll.config.TRAIT_STOP_BAND) or 4
					local n = skip:applyTraitSkipList(stopBand)
					skip:setStatus(string.format("ตั้ง FastMode + TraitSkip (%d รายการ) สำเร็จ ✓", n))
					self:notify("Auto Skip", string.format("ตั้ง FastMode + TraitSkip (%d รายการ) สำเร็จ ✓", n), "zap")
				end)
			end,
		})

		table.insert(self.refreshers, function()
			local fm = LocalPlayer:GetAttribute("Setting_FastMode") == true
			safeSetParagraph(
				skipInfo,
				string.format("Skipped: %d ครั้ง · FastMode: %s", skip.skippedCount or 0, fm and "ON" or "OFF"),
				"Status: " .. tostring(skip.statusText)
			)
			safeSetToggle(skipMain, skip.config.ENABLED == true)
			safeSetToggle(cutTgl, skip.config.SKIP_CUTSCENES == true)
			safeSetToggle(popTgl, skip.config.SKIP_POPUPS == true)
			safeSetToggle(rollScrTgl, skip.config.SKIP_ROLL_SCREEN == true)
			safeSetToggle(fastTgl, skip.config.FAST_MODE == true)
		end)
	end

	-- WindUI Appearance Controls
	local themeDd = skipTab:Dropdown({
		Title = "WindUI Theme (ธีมหน้าต่าง)",
		Desc = "เลือกเปลี่ยนธีม WindUI ได้ทันทีทั้ง 16 สี",
		Values = WINDUI_THEMES,
		Value = orch.windTheme or "Dark",
		Callback = function(selected)
			if self.syncing then return end
			orch.windTheme = selected
			pcall(function()
				self.WindUI:SetTheme(selected)
			end)
			self:notify("Theme", "เปลี่ยนธีมเป็น " .. tostring(selected) .. " แล้ว", "palette", 2)
		end,
	})

	skipTab:Toggle({
		Title = "Window Transparency (พื้นหลังกระจกโปร่งแสง)",
		Value = self.transparent,
		Callback = function(v)
			if self.syncing then return end
			self.transparent = v
			pcall(function()
				self.window:ToggleTransparency(v)
			end)
		end,
	})

	if type(self.onSwitchBuiltin) == "function" then
		skipTab:Button({
			Title = "สลับไปใช้หน้าต่าง Stud-UI (Built-in)",
			Desc = "ปิด WindUI แล้วเปิดหน้าต่าง Stud-UI ที่ฝังไว้ในตัว (ไม่ใช้เน็ตเพิ่ม)",
			Icon = "blocks",
			Callback = function()
				task.spawn(self.onSwitchBuiltin)
			end,
		})
	end

	table.insert(self.refreshers, function()
		safeSetDropdown(themeDd, orch.windTheme or "Dark")
	end)
end

function WindUIHub:refresh()
	if not self.running then
		return
	end
	self.syncing = true

	-- Update Topbar Raid / Candy Tags
	if self.orch then
		local okR, raidOn, raidSec = pcall(function()
			return self.orch:getRaidCountdown()
		end)
		local okC, candyOn, candySec = pcall(function()
			return self.orch:getCandyCountdown()
		end)
		if okR and self.raidTag then
			pcall(function()
				self.raidTag:SetTitle(raidOn and ("RAID " .. Utils.fmtTime(raidSec)) or ("Raid " .. Utils.fmtTime(raidSec)))
				if type(self.raidTag.SetColor) == "function" then
					self.raidTag:SetColor(raidOn and Color3.fromHex("#EF4444") or Color3.fromHex("#F59E0B"))
				end
			end)
		end
		if okC and self.candyTag then
			pcall(function()
				self.candyTag:SetTitle(candyOn and ("CANDY " .. Utils.fmtTime(candySec)) or ("Candy " .. Utils.fmtTime(candySec)))
				if type(self.candyTag.SetColor) == "function" then
					self.candyTag:SetColor(candyOn and Color3.fromHex("#F43F5E") or Color3.fromHex("#EC4899"))
				end
			end)
		end
	end

	for _, fn in ipairs(self.refreshers) do
		pcall(fn)
	end

	-- Update persistent top-right active module counter badge
	if self.dockBadge then
		local count = 0
		for _, mod in pairs(self.mods) do
			if mod and type(mod.isEnabled) == "function" then
				local okOn, on = pcall(function()
					return mod:isEnabled()
				end)
				if okOn and on then
					count = count + 1
				end
			end
		end
		self.dockBadge.Visible = count > 0
		self.dockBadge.Text = tostring(count) .. " ON"
	end

	self.syncing = false
end

function WindUIHub:destroy()
	self.running = false
	if self.tickerThread then
		pcall(task.cancel, self.tickerThread)
		self.tickerThread = nil
	end
	for _, conn in ipairs(self.connections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(self.connections)
	if self.dockGui and self.dockGui.Parent then
		pcall(function()
			self.dockGui:Destroy()
		end)
		self.dockGui = nil
		self.dockBadge = nil
	end
	if self.settingsBtn and self.settingsBtn.Parent then
		pcall(function()
			self.settingsBtn:Destroy()
		end)
		self.settingsBtn = nil
	end
	if self.window and type(self.window.Destroy) == "function" then
		pcall(function()
			self.window:Destroy()
		end)
	end
	self.window = nil
end

return WindUIHub
