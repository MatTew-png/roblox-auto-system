--!strict
--[[
	Core Utilities — Shared helpers for Destroy Planets for Powers Auto Hub v3.0
	- Safe require / remote lookup
	- Number & countdown formatting
	- Character / Ship / Pathfinding / ProximityPrompt helpers
	- JSON Config persistence (readfile / writefile with graceful fallback)
	- Anti-AFK (LocalPlayer.Idled + VirtualUser)
]]

local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualInputManager = game:GetService("VirtualInputManager")
local VirtualUser = game:GetService("VirtualUser")

local LocalPlayer = Players.LocalPlayer

local Utils = {}

Utils.CONFIG_FILE = "RobloxAutoHub_DPfP_v3.json"

function Utils.make(className: string, props: { [string]: any }, parent: Instance?): any
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		(obj :: any)[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

function Utils.safeRequire(parent: Instance?, childName: string, timeout: number?): any
	if not parent then
		return nil
	end
	local mod = parent:FindFirstChild(childName) or parent:WaitForChild(childName, timeout or 5)
	if not mod or not mod:IsA("ModuleScript") then
		return nil
	end
	local ok, res = pcall(require, mod)
	if ok and type(res) == "table" then
		return res
	end
	return nil
end

function Utils.getShared(name: string, timeout: number?): any
	local shared = ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage:WaitForChild("Shared", timeout or 5)
	return Utils.safeRequire(shared, name, timeout)
end

function Utils.getRemote(name: string, timeout: number?): Instance?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes") or ReplicatedStorage:WaitForChild("Remotes", timeout or 5)
	if not remotes then
		return nil
	end
	local found = remotes:FindFirstChild(name)
	if found then
		return found
	end
	if timeout and timeout > 0 then
		return remotes:WaitForChild(name, timeout)
	end
	return nil
end

function Utils.fmtNum(n: number?): string
	if type(n) ~= "number" or n ~= n then
		return "0"
	end
	if n == math.huge or n == -math.huge then
		return "INF"
	end
	local absN = math.abs(n)
	local suffixes = {
		"", "K", "M", "B", "T",
		"Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc",
		"Ud", "Dd", "Td", "Qad", "Qid", "Sxd", "Spd", "Ocd", "Nod", "Vg",
		"Uvg", "Dvg", "Tvg", "Qavg", "Qivg", "Sxvg", "Spvg", "Ocvg", "Novg", "Tg",
	}
	local idx = 1
	while absN >= 1000 and idx < #suffixes do
		absN /= 1000
		idx += 1
	end
	if idx == 1 then
		return tostring(math.floor(n + 0.5))
	end
	local sign = if n < 0 then "-" else ""
	if absN >= 1000 then
		return string.format("%s%.2e", sign, math.abs(n))
	elseif absN >= 100 then
		return string.format("%s%.0f%s", sign, absN, suffixes[idx])
	elseif absN >= 10 then
		return string.format("%s%.1f%s", sign, absN, suffixes[idx])
	end
	return string.format("%s%.2f%s", sign, absN, suffixes[idx])
end

function Utils.fmtTime(sec: number): string
	local s = math.max(0, math.floor(sec + 0.5))
	local m = math.floor(s / 60)
	local r = s % 60
	return string.format("%02d:%02d", m, r)
end

function Utils.decodeJsonList(raw: any): { any }
	if type(raw) ~= "string" or raw == "" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if ok and type(decoded) == "table" then
		return decoded
	end
	return {}
end

function Utils.decodeJsonSet(raw: any): { [any]: boolean }
	local out: { [any]: boolean } = {}
	local decoded = Utils.decodeJsonList(raw)
	for k, v in pairs(decoded) do
		if type(k) == "number" then
			out[v] = true
		elseif v == true then
			out[k] = true
		end
	end
	return out
end

function Utils.getCharParts(): (Model?, Humanoid?, BasePart?)
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

function Utils.getMyShip(): Model?
	local ships = workspace:FindFirstChild("Ships")
	if not ships then
		return nil
	end
	local direct = ships:FindFirstChild(tostring(LocalPlayer.UserId))
	if direct and direct:IsA("Model") then
		return direct
	end
	for _, child in ipairs(ships:GetChildren()) do
		if child:IsA("Model") and child:GetAttribute("OwnerUserId") == LocalPlayer.UserId then
			return child
		end
	end
	return nil
end

function Utils.walkToPosition(targetPos: Vector3, arriveDist: number, shouldContinue: (() -> boolean)?): boolean
	local _, hum, hrp = Utils.getCharParts()
	if not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveDist then
		return true
	end

	local function alive(): boolean
		if shouldContinue and not shouldContinue() then
			return false
		end
		return true
	end

	local path = PathfindingService:CreatePath({
		AgentRadius = 2.5,
		AgentHeight = 5.5,
		AgentCanJump = true,
		WaypointSpacing = 4,
	})
	local ok = pcall(function()
		path:ComputeAsync(hrp.Position, targetPos)
	end)

	local waypoints = if ok and path.Status == Enum.PathStatus.Success then path:GetWaypoints() else nil
	if not waypoints or #waypoints < 2 then
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while alive() and (os.clock() - t0) < 5.5 do
			_, hum, hrp = Utils.getCharParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveDist then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.1)
		end
		return hrp ~= nil and (hrp.Position - targetPos).Magnitude <= arriveDist + 2
	end

	for i = 2, #waypoints do
		if not alive() then
			return false
		end
		_, hum, hrp = Utils.getCharParts()
		if not hum or not hrp then
			return false
		end
		if (hrp.Position - targetPos).Magnitude <= arriveDist then
			hum:MoveTo(hrp.Position)
			return true
		end
		local wp = waypoints[i]
		if wp.Action == Enum.PathWaypointAction.Jump and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
		hum:MoveTo(wp.Position)
		local wpT0 = os.clock()
		while alive() and (os.clock() - wpT0) < 2.8 do
			_, hum, hrp = Utils.getCharParts()
			if not hum or not hrp then
				return false
			end
			local dx = wp.Position.X - hrp.Position.X
			local dz = wp.Position.Z - hrp.Position.Z
			if math.sqrt(dx * dx + dz * dz) <= 3.5 then
				break
			end
			task.wait(0.1)
		end
	end

	_, hum, hrp = Utils.getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= arriveDist + 2
	end
	return false
end

function Utils.triggerPrompt(prompt: ProximityPrompt)
	local okFire = pcall(function()
		local fn = (getfenv() :: any).fireproximityprompt
		if type(fn) == "function" then
			fn(prompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire then
		local key = if prompt.KeyboardKeyCode ~= Enum.KeyCode.None then prompt.KeyboardKeyCode else Enum.KeyCode.E
		local hold = math.max(0.14, (prompt.HoldDuration or 0) + 0.20)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(hold)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
end

function Utils.saveConfig(data: { [string]: any }): boolean
	local ok, encoded = pcall(HttpService.JSONEncode, HttpService, data)
	if not ok or type(encoded) ~= "string" then
		return false
	end
	local okWrite = pcall(function()
		local fn = (getfenv() :: any).writefile
		if type(fn) == "function" then
			fn(Utils.CONFIG_FILE, encoded)
		else
			error("writefile unavailable")
		end
	end)
	return okWrite
end

function Utils.loadConfig(): { [string]: any }?
	local okRead, raw = pcall(function()
		local env = getfenv() :: any
		if type(env.isfile) == "function" and not env.isfile(Utils.CONFIG_FILE) then
			return nil
		end
		if type(env.readfile) == "function" then
			return env.readfile(Utils.CONFIG_FILE)
		end
		return nil
	end)
	if not okRead or type(raw) ~= "string" or raw == "" then
		return nil
	end
	local okDec, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if okDec and type(decoded) == "table" then
		return decoded
	end
	return nil
end

function Utils.attachAntiAFK(enabledGetter: () -> boolean): RBXScriptConnection
	return LocalPlayer.Idled:Connect(function()
		if not enabledGetter() then
			return
		end
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new(0, 0))
		end)
	end)
end

return Utils
