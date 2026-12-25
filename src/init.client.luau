--[[
	Roblox Auto System v4.1 — WindUI Edition (Pinned v1.6.66) + Automatic Stud-UI Fallback
	- Primary UI: WindUI v1.6.66 (Sidebar, Search, Lucide Icons, Live Topbar Tags, Rank ProgressBar, 16 Themes)
	- Automatic Fallback: Built-in Stud-UI AutoHub v4.0 (0 external deps) if WindUI cannot be fetched
	- Full-loop Destroy Planets for Powers automation (v3.7 engine untouched)
	- Pure Lua 5.1 / Luau compatible + synchronous hot-reload teardown
]]

local CLEANUP_KEY = "__ROBLOX_AUTO_SYSTEM_STOP__"

local function killPreviousInstance()
	local okGenv, genv = pcall(function()
		return getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[CLEANUP_KEY]) == "function" then
		pcall(genv[CLEANUP_KEY])
		genv[CLEANUP_KEY] = nil
	end
	if type(_G[CLEANUP_KEY]) == "function" then
		pcall(_G[CLEANUP_KEY])
		_G[CLEANUP_KEY] = nil
	end
end
killPreviousInstance()

print("[AutoHub v4.1] Starting Destroy Planets Auto Hub (WindUI + Stud-UI Fallback)...")

local Utils = require(script.core.Utils)
local Orchestrator = require(script.core.Orchestrator)
local AutoHub = require(script.ui.AutoHub)
local WindUIHub = require(script.ui.WindUIHub)
local Dashboard = require(script.modules.Dashboard)
local AutoCombat = require(script.modules.AutoCombat)
local AutoTrain = require(script.modules.AutoTrain)
local AutoEconomy = require(script.modules.AutoEconomy)
local AutoEvents = require(script.modules.AutoEvents)
local AutoRoll = require(script.modules.AutoRoll)
local AutoRankUp = require(script.modules.AutoRankUp)
local AutoSkip = require(script.modules.AutoSkip)

local orch = Orchestrator.new()

local autoTrain = AutoTrain.new(orch)
local autoCombat = AutoCombat.new(orch)
local autoEconomy = AutoEconomy.new(orch)
local autoEvents = AutoEvents.new(orch, autoCombat)
local autoRoll = AutoRoll.new(orch)
local autoRankUp = AutoRankUp.new(orch)
local autoSkip = AutoSkip.new(orch)
local dashboard = Dashboard.new(orch, autoEconomy)

orch:registerModule("train", autoTrain)
orch:registerModule("combat", autoCombat)
orch:registerModule("economy", autoEconomy)
orch:registerModule("events", autoEvents)
orch:registerModule("roll", autoRoll)
orch:registerModule("rank", autoRankUp)
orch:registerModule("skip", autoSkip)

local saved = Utils.loadConfig()
if saved then
	pcall(function()
		orch:importConfig(saved)
	end)
end

local activeHub = nil
local uiMode = "WindUI"

local function mountBuiltinHub()
	if activeHub then
		pcall(function()
			activeHub:destroy()
		end)
		activeHub = nil
	end
	local hub = AutoHub.new({
		guiName = "RobloxAutoHubGui",
		title = "Auto Hub v4.1",
		toggleKey = Enum.KeyCode.F6,
		orchestrator = orch,
		theme = orch.uiTheme,
	})
	hub:addTab({
		id = "home",
		label = "🏠 Home",
		isActive = function() return dashboard:isEnabled() end,
		mount = function(page, palette, onChanged) return dashboard:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "combat",
		label = "⚔️ Combat",
		isActive = function() return autoCombat:isEnabled() end,
		mount = function(page, palette, onChanged) return autoCombat:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "train",
		label = "🥊 Train",
		isActive = function() return autoTrain:isEnabled() end,
		mount = function(page, palette, onChanged) return autoTrain:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "economy",
		label = "💰 Econ",
		isActive = function() return autoEconomy:isEnabled() end,
		mount = function(page, palette, onChanged) return autoEconomy:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "events",
		label = "⏱️ Events",
		isActive = function() return autoEvents:isEnabled() end,
		mount = function(page, palette, onChanged) return autoEvents:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "roll",
		label = "🎲 Roll",
		isActive = function() return autoRoll:isEnabled() end,
		mount = function(page, palette, onChanged) return autoRoll:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "rank",
		label = "⬆️ Rank",
		isActive = function() return autoRankUp:isEnabled() end,
		mount = function(page, palette, onChanged) return autoRankUp:mountTab(page, palette, onChanged) end,
	})
	hub:addTab({
		id = "skip",
		label = "⏭️ Skip",
		isActive = function() return autoSkip:isEnabled() end,
		mount = function(page, palette, onChanged) return autoSkip:mountTab(page, palette, onChanged) end,
	})
	activeHub = hub
	uiMode = "StudUI"
	hub:refresh()
	return hub
end

local windHub, windErr = WindUIHub.tryCreate({
	title = "Auto Hub v4.1",
	toggleKey = Enum.KeyCode.F6,
	orchestrator = orch,
	modules = {
		dashboard = dashboard,
		combat = autoCombat,
		train = autoTrain,
		economy = autoEconomy,
		events = autoEvents,
		roll = autoRoll,
		rank = autoRankUp,
		skip = autoSkip,
	},
	onSwitchBuiltin = function()
		mountBuiltinHub()
		pcall(function()
			game:GetService("StarterGui"):SetCore("SendNotification", {
				Title = "🧱 Auto Hub v4.1 (Stud-UI)",
				Text = "สลับมาใช้หน้าต่าง Stud-UI (Built-in) เรียบร้อยแล้ว",
				Duration = 3,
			})
		end)
	end,
})

if windHub then
	activeHub = windHub
	uiMode = "WindUI"
else
	warn("[AutoHub v4.1] WindUI unavailable (" .. tostring(windErr) .. "), falling back to Built-in Stud-UI!")
	mountBuiltinHub()
end

orch:onChange(function()
	if activeHub and type(activeHub.refresh) == "function" then
		pcall(function()
			activeHub:refresh()
		end)
	end
end)

autoSkip:start()
autoTrain:start()
autoCombat:start()
autoEconomy:start()
autoEvents:start()
autoRoll:start()
autoRankUp:start()

if activeHub and type(activeHub.refresh) == "function" then
	pcall(function()
		activeHub:refresh()
	end)
end

if uiMode == "WindUI" then
	print("[AutoHub v4.1] Ready with WindUI v1.6.66! Press F6 to toggle.")
	pcall(function()
		activeHub:notify(
			"⚡ Auto Hub v4.1 (WindUI)",
			"โหลด WindUI v1.6.66 สำเร็จ! กด F6 ซ่อน/เปิด หรือเปลี่ยน 16 ธีมได้ในแท็บ Skip & UI",
			"zap",
			4
		)
	end)
else
	print("[AutoHub v4.1] Ready with Built-in Stud-UI fallback! Press F6 to toggle.")
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = "🧱 Auto Hub v4.1 (Fallback)",
			Text = "โหลด WindUI ไม่ได้ → สลับมาใช้หน้าต่าง Stud-UI ให้อัตโนมัติแล้ว!",
			Duration = 4,
		})
	end)
end

local function stopAll()
	pcall(function() autoSkip:destroy() end)
	pcall(function() autoEvents:destroy() end)
	pcall(function() autoCombat:destroy() end)
	pcall(function() autoTrain:destroy() end)
	pcall(function() autoEconomy:destroy() end)
	pcall(function() autoRoll:destroy() end)
	pcall(function() autoRankUp:destroy() end)
	pcall(function() dashboard:destroy() end)
	if activeHub then
		pcall(function() activeHub:destroy() end)
		activeHub = nil
	end
	pcall(function() orch:destroy() end)
	if _G[CLEANUP_KEY] == stopAll then
		_G[CLEANUP_KEY] = nil
	end
	pcall(function()
		local genv = getgenv()
		if type(genv) == "table" and genv[CLEANUP_KEY] == stopAll then
			genv[CLEANUP_KEY] = nil
		end
	end)
end

_G[CLEANUP_KEY] = stopAll
pcall(function()
	local genv = getgenv()
	if type(genv) == "table" then
		genv[CLEANUP_KEY] = stopAll
	end
end)
