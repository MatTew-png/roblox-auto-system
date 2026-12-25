--[[
	Roblox Auto System v3.2 — Executor-Safe Full-Loop Client Entrypoint (Destroy Planets for Powers)
	- Real planet positioning + live-rock Raycast + exact WeaponClient/FistClient/ActionClient skill firing
	- Never switches your equipped weapon (you choose your own weapon/skills!)
	- Built-in AutoSkip (TravelCutscene, ObtainCutscene, RollScreen, Popups, FastMode, TraitSkip)
	- Instant UI mount (< 50ms) + synchronous hot-reload teardown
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

print("[AutoHub v4.0] Starting Destroy Planets Auto Hub (Stud-UI Edition)...")

local Utils = require(script.core.Utils)
local Orchestrator = require(script.core.Orchestrator)
local AutoHub = require(script.ui.AutoHub)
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

local hub = AutoHub.new({
	guiName = "RobloxAutoHubGui",
	title = "Auto Hub v4.0",
	toggleKey = Enum.KeyCode.F6,
	orchestrator = orch,
	theme = orch.uiTheme,
})

orch:onChange(function()
	hub:refresh()
end)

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

autoSkip:start()
autoTrain:start()
autoCombat:start()
autoEconomy:start()
autoEvents:start()
autoRoll:start()
autoRankUp:start()
hub:refresh()

print("[AutoHub v4.0] Ready! Press F6 or click top-right '⚡ Auto Hub v4' button.")
pcall(function()
	game:GetService("StarterGui"):SetCore("SendNotification", {
		Title = "🧱 Auto Hub v4.0 (Stud-UI)",
		Text = "โฉมใหม่ Stud-UI + เปลี่ยนธีมได้ 6 สไตล์ (กดปุ่มมุมขวาบนของหน้าต่าง)",
		Duration = 4,
	})
end)

local function stopAll()
	pcall(function() autoSkip:destroy() end)
	pcall(function() autoEvents:destroy() end)
	pcall(function() autoCombat:destroy() end)
	pcall(function() autoTrain:destroy() end)
	pcall(function() autoEconomy:destroy() end)
	pcall(function() autoRoll:destroy() end)
	pcall(function() autoRankUp:destroy() end)
	pcall(function() dashboard:destroy() end)
	pcall(function() hub:destroy() end)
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
