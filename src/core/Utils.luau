--[[
	Core Utilities v3.2 — Executor-Safe, Zero-Blocking Helpers (Destroy Planets for Powers)
	- Pure Lua 5.1 / Luau compatible (zero type annotations, zero `::` casts, zero `getfenv()`)
	- Non-blocking FindFirstChild remote & Shared config lookups
	- Flight, hover-at-planet, return-to-ship, and GUI Skip button click helpers
]]

local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local okVIM, VirtualInputManager = pcall(function()
	return game:GetService("VirtualInputManager")
end)
if not okVIM then
	VirtualInputManager = nil
end

local okVU, VirtualUser = pcall(function()
	return game:GetService("VirtualUser")
end)
if not okVU then
	VirtualUser = nil
end

local LocalPlayer = Players.LocalPlayer

local Utils = {}

Utils.CONFIG_FILE = "RobloxAutoHub_DPfP_v3.json"
Utils._sharedCache = {}
Utils._sharedFailAt = {}

function Utils.make(className, props, parent)
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		obj[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

function Utils.getShared(name)
	if Utils._sharedCache[name] ~= nil then
		return Utils._sharedCache[name]
	end
	local lastFail = Utils._sharedFailAt[name]
	if lastFail and (os.clock() - lastFail) < 5.0 then
		return nil
	end
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	if not shared then
		return nil
	end
	local mod = shared:FindFirstChild(name)
	if not mod or not mod:IsA("ModuleScript") then
		return nil
	end
	local ok, res = pcall(require, mod)
	if ok and type(res) == "table" then
		Utils._sharedCache[name] = res
		Utils._sharedFailAt[name] = nil
		return res
	end
	if not lastFail then
		warn("[AutoHub] Shared require failed for " .. tostring(name) .. " (using built-in fallback): " .. tostring(res))
	end
	Utils._sharedFailAt[name] = os.clock()
	return nil
end

function Utils.getRemote(name)
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	if not remotes then
		return nil
	end
	return remotes:FindFirstChild(name)
end

function Utils.fmtNum(n)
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
		absN = absN / 1000
		idx = idx + 1
	end
	if idx == 1 then
		return tostring(math.floor(n + 0.5))
	end
	local sign = n < 0 and "-" or ""
	if absN >= 1000 then
		return string.format("%s%.2e", sign, math.abs(n))
	elseif absN >= 100 then
		return string.format("%s%.0f%s", sign, absN, suffixes[idx])
	elseif absN >= 10 then
		return string.format("%s%.1f%s", sign, absN, suffixes[idx])
	end
	return string.format("%s%.2f%s", sign, absN, suffixes[idx])
end

function Utils.fmtTime(sec)
	local s = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
	local m = math.floor(s / 60)
	local r = s % 60
	return string.format("%02d:%02d", m, r)
end

function Utils.decodeJsonList(raw)
	if type(raw) ~= "string" or raw == "" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if ok and type(decoded) == "table" then
		return decoded
	end
	return {}
end

function Utils.decodeJsonSet(raw)
	local out = {}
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

function Utils.getCharParts()
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

function Utils.getMyShip()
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

function Utils.isAboardShip()
	local _, _, hrp = Utils.getCharParts()
	if not hrp then
		return false
	end
	local shipZone = Utils.getShared("ShipZone")
	if shipZone and shipZone.Aboard then
		local ok, res = pcall(shipZone.Aboard, hrp.Position)
		if ok then
			return res ~= nil
		end
	end
	local myShip = Utils.getMyShip()
	if myShip then
		local okP, pivot = pcall(function()
			return myShip:GetPivot()
		end)
		if okP and typeof(pivot) == "CFrame" then
			return (hrp.Position - pivot.Position).Magnitude < 110
		end
	end
	return false
end

function Utils.setFlight(enabled)
	local ps = LocalPlayer:FindFirstChild("PlayerScripts")
	local cmd = ps and ps:FindFirstChild("FlightCommand")
	if cmd and cmd:IsA("BindableEvent") then
		local char = LocalPlayer.Character
		local isFlying = char and char:GetAttribute("Flying") == true
		if enabled and not isFlying then
			pcall(function()
				cmd:Fire("Start")
			end)
		elseif not enabled and isFlying then
			pcall(function()
				cmd:Fire("Stop")
			end)
		end
	end
end

function Utils.hoverAtTarget(hoverPos, lookAtPos)
	local char, _, hrp = Utils.getCharParts()
	if not char or not hrp then
		return false
	end
	Utils.setFlight(true)
	local cf = CFrame.lookAt(hoverPos, lookAtPos)
	hrp.CFrame = cf
	pcall(function()
		hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
		hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
	end)
	return true
end

function Utils.returnToMyShip()
	local char, hum, hrp = Utils.getCharParts()
	if not hum or not hrp then
		return false
	end
	local myShip = Utils.getMyShip()
	if not myShip then
		return false
	end
	local spawnCF = nil
	local shipZone = Utils.getShared("ShipZone")
	if shipZone and shipZone.Spawn then
		local ok, cf = pcall(shipZone.Spawn, myShip)
		if ok and typeof(cf) == "CFrame" then
			spawnCF = cf
		end
	end
	if not spawnCF then
		local sp = myShip:FindFirstChild("ShipSpawn", true)
		if sp and sp:IsA("BasePart") then
			spawnCF = sp.CFrame
		else
			local attr = myShip:GetAttribute("SpawnAt")
			if typeof(attr) == "CFrame" then
				spawnCF = attr
			else
				local okP, piv = pcall(function()
					return myShip:GetPivot()
				end)
				if okP and typeof(piv) == "CFrame" then
					spawnCF = piv * CFrame.new(0, 6, 0)
				end
			end
		end
	end
	-- Stop flight first and give FlightClient a beat to release velocity/camera locks
	local wasFlying = char and char:GetAttribute("Flying") == true
	Utils.setFlight(false)
	if wasFlying then
		pcall(function()
			local ps = LocalPlayer:FindFirstChild("PlayerScripts")
			local retEvt = ps and ps:FindFirstChild("ReturnToShip")
			if retEvt and retEvt:IsA("BindableEvent") then
				retEvt:Fire()
			end
		end)
		task.wait(0.08)
	end
	if spawnCF then
		hrp.CFrame = spawnCF + Vector3.new(0, 3, 0)
		pcall(function()
			hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
			hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
		end)
		-- Ensure camera re-attaches cleanly to the player (fixes detached space camera / "หลุดโฟกัส")
		pcall(function()
			local cam = workspace.CurrentCamera
			if cam and hum and hum.Parent then
				if cam.CameraType ~= Enum.CameraType.Custom then
					cam.CameraType = Enum.CameraType.Custom
				end
				if cam.CameraSubject ~= hum then
					cam.CameraSubject = hum
				end
			end
		end)
		return true
	end
	return false
end

function Utils.clickGuiButton(btn)
	if not btn or not btn:IsA("GuiButton") then
		return false
	end
	-- Method 1: firesignal (instant, zero mouse interference)
	local okSig = pcall(function()
		if type(firesignal) == "function" then
			firesignal(btn.Activated)
			firesignal(btn.MouseButton1Click)
		else
			error("no firesignal")
		end
	end)
	if okSig then
		return true
	end
	-- Method 2: getconnections
	local okConn = pcall(function()
		if type(getconnections) == "function" then
			local fired = false
			for _, conn in ipairs(getconnections(btn.Activated)) do
				if conn.Fire then
					conn:Fire()
					fired = true
				elseif conn.Function then
					task.spawn(conn.Function)
					fired = true
				end
			end
			if not fired then
				error("no activated conns")
			end
		else
			error("no getconnections")
		end
	end)
	if okConn then
		return true
	end
	-- Method 3: VirtualInputManager click at button center
	if VirtualInputManager and btn.Visible then
		local okClick = pcall(function()
			local pos = btn.AbsolutePosition + btn.AbsoluteSize * 0.5
			VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 1)
			task.wait(0.03)
			VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 1)
		end)
		return okClick
	end
	return false
end

function Utils.walkToPosition(targetPos, arriveDist, shouldContinue)
	local _, hum, hrp = Utils.getCharParts()
	if not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveDist then
		return true
	end

	local function alive()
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

	local waypoints = (ok and path.Status == Enum.PathStatus.Success) and path:GetWaypoints() or nil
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

function Utils.triggerPrompt(prompt)
	local okFire = pcall(function()
		if type(fireproximityprompt) == "function" then
			fireproximityprompt(prompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire and VirtualInputManager then
		local key = (prompt.KeyboardKeyCode ~= Enum.KeyCode.None) and prompt.KeyboardKeyCode or Enum.KeyCode.E
		local hold = math.max(0.14, (prompt.HoldDuration or 0) + 0.20)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(hold)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
end

function Utils.saveConfig(data)
	local ok, encoded = pcall(HttpService.JSONEncode, HttpService, data)
	if not ok or type(encoded) ~= "string" then
		return false
	end
	local okWrite = pcall(function()
		if type(writefile) == "function" then
			writefile(Utils.CONFIG_FILE, encoded)
		else
			error("writefile unavailable")
		end
	end)
	return okWrite
end

function Utils.loadConfig()
	local okRead, raw = pcall(function()
		if type(isfile) == "function" and not isfile(Utils.CONFIG_FILE) then
			return nil
		end
		if type(readfile) == "function" then
			return readfile(Utils.CONFIG_FILE)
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

function Utils.attachAntiAFK(enabledGetter)
	return LocalPlayer.Idled:Connect(function()
		if not enabledGetter() then
			return
		end
		if VirtualUser then
			pcall(function()
				VirtualUser:CaptureController()
				VirtualUser:ClickButton2(Vector2.new(0, 0))
			end)
		end
	end)
end

return Utils
