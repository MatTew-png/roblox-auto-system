--!strict
--[[
	Roblox Auto System — Modular Client Entrypoint (Destroy Planets for Powers)
	Wires AutoTrain, AutoRoll, and AutoRankUp into AutoHub with synchronous kill-old-instance lifecycle.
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

local AutoHub = require(script.ui.AutoHub)
local AutoTrain = require(script.modules.AutoTrain)
local AutoRoll = require(script.modules.AutoRoll)
local AutoRankUp = require(script.modules.AutoRankUp)

local hub = AutoHub.new({
	guiName = "RobloxAutoHubGui",
	title = "Auto Hub v2.1",
	toggleKey = Enum.KeyCode.F6,
})

local autoTrain = AutoTrain.new()
local autoRoll = AutoRoll.new()
local autoRankUp = AutoRankUp.new()

-- Allow AutoRoll to pause AutoTrain briefly when walking to CollectPrompt
autoRoll.trainModule = autoTrain

hub:addTab({
	id = "train",
	label = "🥊 Train",
	isActive = function() return autoTrain:isEnabled() end,
	mount = function(page, palette, onChanged)
		return autoTrain:mountTab(page, palette, onChanged)
	end,
})

hub:addTab({
	id = "roll",
	label = "🎲 Roll",
	isActive = function() return autoRoll:isEnabled() end,
	mount = function(page, palette, onChanged)
		return autoRoll:mountTab(page, palette, onChanged)
	end,
})

hub:addTab({
	id = "rank",
	label = "⬆️ Rank",
	isActive = function() return autoRankUp:isEnabled() end,
	mount = function(page, palette, onChanged)
		return autoRankUp:mountTab(page, palette, onChanged)
	end,
})

autoTrain:start()
autoRoll:start()
autoRankUp:start()
hub:refresh()

local function stopAll()
	autoTrain:destroy()
	autoRoll:destroy()
	autoRankUp:destroy()
	hub:destroy()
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
