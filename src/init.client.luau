--!strict
--[[
	Roblox Auto System v3.0 — Full-Loop Client Entrypoint (Destroy Planets for Powers)
	Wires Orchestrator + 7 modules (Dashboard, Combat, Train, Economy, Events, Roll, RankUp)
	into AutoHub v3.0 with synchronous kill-old-instance hot-reload cleanup.
]]

local CLEANUP_KEY = "__ROBLOX_AUTO_SYSTEM_STOP__"

local function killPreviousInstance()
	local okGenv, genv = pcall(function()
		return (getfenv() :: any).getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[CLEANUP_KEY]) == "function" then
		pcall(genv[CLEANUP_KEY])
		genv[CLEANUP_KEY] = nil
	end
	if type((_G :: any)[CLEANUP_KEY]) == "function" then
		pcall((_G :: any)[CLEANUP_KEY])
		(_G :: any)[CLEANUP_KEY] = nil
	end
end
killPreviousInstance()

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

local orch = Orchestrator.new()

local autoTrain = AutoTrain.new(orch)
local autoCombat = AutoCombat.new(orch)
local autoEconomy = AutoEconomy.new(orch)
local autoEvents = AutoEvents.new(orch, autoCombat)
local autoRoll = AutoRoll.new(orch)
local autoRankUp = AutoRankUp.new(orch)
local dashboard = Dashboard.new(orch, autoEconomy)

orch:registerModule("train", autoTrain)
orch:registerModule("combat", autoCombat)
orch:registerModule("economy", autoEconomy)
orch:registerModule("events", autoEvents)
orch:registerModule("roll", autoRoll)
orch:registerModule("rank", autoRankUp)

-- Restore previously saved user profile if available
local saved = Utils.loadConfig()
if saved then
	orch:importConfig(saved)
end

local hub = AutoHub.new({
	guiName = "RobloxAutoHubGui",
	title = "Auto Hub v3.0",
	toggleKey = Enum.KeyCode.F6,
	orchestrator = orch,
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

autoTrain:start()
autoCombat:start()
autoEconomy:start()
autoEvents:start()
autoRoll:start()
autoRankUp:start()
hub:refresh()

local function stopAll()
	autoEvents:destroy()
	autoCombat:destroy()
	autoTrain:destroy()
	autoEconomy:destroy()
	autoRoll:destroy()
	autoRankUp:destroy()
	dashboard:destroy()
	hub:destroy()
	orch:destroy()
	if (_G :: any)[CLEANUP_KEY] == stopAll then
		(_G :: any)[CLEANUP_KEY] = nil
	end
	pcall(function()
		local genv = (getfenv() :: any).getgenv()
		if type(genv) == "table" and genv[CLEANUP_KEY] == stopAll then
			genv[CLEANUP_KEY] = nil
		end
	end)
end

(_G :: any)[CLEANUP_KEY] = stopAll
pcall(function()
	local genv = (getfenv() :: any).getgenv()
	if type(genv) == "table" then
		genv[CLEANUP_KEY] = stopAll
	end
end)
