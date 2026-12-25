--[[
	AutoCombat Module v3.2 — Forensic Rewrite (Real Planet Positioning + Live-Rock Raycast + Exact Skill Dispatch)
	- NEVER changes your equipped weapon/Fist (you choose your own weapon!)
	- Flies & hovers directly outside the planet's live carved rock surface (outside ShipZone, well inside Punch & Weapon reach)
	- Multi-angle workspace:Raycast against {workspace.Planets, workspace.Terrain} so hits always connect as the planet shrinks to its Core
	- Exact WeaponClient / FistClient / ActionClient dispatch:
	  * Resolves WeaponConfig.ById[weapon] & Sukuna Forms[SukunaForm]
	  * Fires Remotes.Punch ONLY when Fist or style.Punches == true
	  * Dispatches Pattern.Kind == "Form" / "Haki" / "Clone" as self-cast (planetId="", hrp.Position)
	  * Dispatches Pattern.Channel (e.g. WorldFlame) with Aim + "Release"
	  * Dispatches targeted skills with exact RightVector + alternating Tilt
	  * Dispatches FistSkill ("Haki", "Storm", "Charge" -> "Strike") checking WeaponLevel_Fist
]]

local Players = game:GetService("Players")

local Utils = require(script.Parent.Parent.core.Utils)

local LocalPlayer = Players.LocalPlayer

local AutoCombat = {}
AutoCombat.__index = AutoCombat

local DEFAULT_CONFIG = {
	ENABLED = false,
	AUTO_TRAVEL = true,
	TRAVEL_MODE = "Push",
	AUTO_SKILLS = true,
	AUTO_DASH_PUNCH = true,
	AUTO_ARTILLERY = true,
	SMART_CYCLE = true,
	COMBAT_BURST_SEC = 22,
	TRAIN_BURST_SEC = 14,
}

local RAY_OFFSETS = {
	Vector3.new(0, 0, 0),
	Vector3.new(0, 0.35, 0),
	Vector3.new(0, -0.35, 0),
	Vector3.new(0.35, 0, 0),
	Vector3.new(-0.35, 0, 0),
	Vector3.new(0, 0, 0.35),
	Vector3.new(0, 0, -0.35),
}

function AutoCombat.new(orchestrator, overrides)
	local cfg = {}
	for k, v in pairs(DEFAULT_CONFIG) do
		cfg[k] = v
	end
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include

	return setmetatable({
		orch = orchestrator,
		config = cfg,
		rayParams = rayParams,
		lastPunchAt = 0,
		lastDashAt = 0,
		lastTravelAt = 0,
		lastArtilleryAt = 0,
		tiltSign = 1,
		fistStrikeBusyUntil = 0,
		channelBusyUntil = 0,
		skillCooldowns = {},
		cycleStart = os.clock(),
		inCombatWindow = true,
		statusText = "ปิดอยู่",
		running = false,
		connections = {},
		loopThread = nil,
		onChangeCallback = nil,
	}, AutoCombat)
end

function AutoCombat:setStatus(text)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoCombat:getDesiredPlanet()
	local _, _, highestUnlocked, nextUnoblit, bestByPower = self.orch:getPlanetProgress()
	local pc = Utils.getShared("PlanetConfig")
	local recMap = (pc and type(pc.Recommended) == "table") and pc.Recommended or nil
	local power = self.orch:getPower()

	if self.config.TRAVEL_MODE == "Push" then
		-- Push next un-obliterated planet if Power is at least 25% of its Recommended Power (or always if no lower match)
		if nextUnoblit then
			local rec = recMap and tonumber(recMap[nextUnoblit.Id]) or 0
			if power >= rec * 0.25 or not bestByPower then
				return nextUnoblit
			end
		end
		return bestByPower or highestUnlocked
	elseif self.config.TRAVEL_MODE == "Farm" then
		return bestByPower or highestUnlocked
	end
	local curId = self.orch:getCurrentPlanetId()
	if curId and pc and pc.ById then
		return pc.ById[curId]
	end
	return highestUnlocked
end

function AutoCombat:findLoadedPlanet(preferId)
	local planets = workspace:FindFirstChild("Planets")
	if not planets then
		return nil, nil, nil, nil
	end

	local function readPlanet(p)
		local pid = p:GetAttribute("PlanetId")
		local center = p:GetAttribute("Center")
		local radius = p:GetAttribute("RadiusStuds")
		if type(pid) ~= "string" or typeof(center) ~= "Vector3" or type(radius) ~= "number" then
			return false, nil, nil, nil
		end
		if pid == "Raid" then
			return false, nil, nil, nil
		end
		if p:GetAttribute("Obliterated") == true then
			return false, nil, nil, nil
		end
		if p:GetAttribute("Look") ~= nil and p:GetAttribute("Loaded") ~= true then
			return false, nil, nil, nil
		end
		return true, pid, center, radius
	end

	if preferId then
		local direct = planets:FindFirstChild(preferId)
		if direct then
			local ok, pid, c, r = readPlanet(direct)
			if ok then
				return direct, pid, c, r
			end
		end
	end

	local _, _, hrp = Utils.getCharParts()
	local bestP = nil
	local bestId = nil
	local bestC = nil
	local bestR = nil
	local bestDist = math.huge

	for _, child in ipairs(planets:GetChildren()) do
		local ok, pid, c, r = readPlanet(child)
		if ok and c then
			local d = hrp and (c - hrp.Position).Magnitude or 0
			if d < bestDist then
				bestDist = d
				bestP = child
				bestId = pid
				bestC = c
				bestR = r
			end
		end
	end
	return bestP, bestId, bestC, bestR
end

-- Real Raycast against live carvable planet voxels (follows planet surface inward to Core!)
function AutoCombat:raycastPlanetRock(center, radius, includeDrones)
	local planets = workspace:FindFirstChild("Planets")
	local filter = { workspace.Terrain }
	if planets then
		table.insert(filter, planets)
	end
	if includeDrones then
		local raidFx = workspace:FindFirstChild("RaidFx")
		local drones = raidFx and raidFx:FindFirstChild("Drones")
		if drones then
			table.insert(filter, drones)
		end
	end
	self.rayParams.FilterDescendantsInstances = filter

	local _, _, hrp = Utils.getCharParts()
	local approachDir = Vector3.new(0, 0.35, 1).Unit
	if hrp then
		local delta = hrp.Position - center
		if delta.Magnitude > 4 then
			approachDir = delta.Unit
		end
	end

	local castOrigin = center + approachDir * (radius + 60)
	local castLen = radius * 2.2 + 120

	-- Try direct center ray first, then 6 slight angles in case center was carved hollow
	for _, off in ipairs(RAY_OFFSETS) do
		local target = center + off * (radius * 0.55)
		local dir = (target - castOrigin)
		if dir.Magnitude > 0.1 then
			local result = workspace:Raycast(castOrigin, dir.Unit * castLen, self.rayParams)
			if result and result.Position then
				if (result.Position - center).Magnitude <= radius + 40 then
					return result.Position, approachDir
				end
			end
		end
	end

	-- Fallback: surface point on planet facing us (or center if near Core)
	local fallbackHit = center + approachDir * math.max(4, radius * 0.45)
	return fallbackHit, approachDir
end

-- Hover directly outside the live rock surface (well inside Punch + Weapon range, outside ShipZone)
function AutoCombat:positionAtRock(center, radius, hitPos, approachDir)
	local hoverDist = math.clamp(radius * 0.22, 18, 36)
	local outDir = (hitPos - center)
	if outDir.Magnitude < 1 then
		outDir = approachDir
	else
		outDir = outDir.Unit
	end
	local hoverPos = hitPos + outDir * hoverDist
	Utils.hoverAtTarget(hoverPos, hitPos)
	return hoverPos
end

function AutoCombat:getActiveWeaponStyle()
	local curWeapon = LocalPlayer:GetAttribute("Weapon")
	if type(curWeapon) ~= "string" then
		return nil, nil
	end
	local wc = Utils.getShared("WeaponConfig")
	if not wc or type(wc.ById) ~= "table" then
		return curWeapon, nil
	end
	local def = wc.ById[curWeapon]
	if not def then
		return curWeapon, nil
	end
	-- Exact WeaponClient Sukuna Forms resolution
	if def.Forms then
		local formIdx = tonumber(LocalPlayer:GetAttribute("SukunaForm")) or 1
		local formDef = def.Forms[formIdx]
		if formDef then
			return curWeapon, formDef
		end
	end
	return curWeapon, def
end

function AutoCombat:fireCombatSuite(planetId, hitPos)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local char, _, hrp = Utils.getCharParts()
	if not char or not hrp then
		return
	end

	local cam = workspace.CurrentCamera
	local baseRight = cam and cam.CFrame.RightVector or hrp.CFrame.RightVector
	local baseUp = cam and cam.CFrame.UpVector or hrp.CFrame.UpVector

	local upgradeConfig = Utils.getShared("UpgradeConfig")
	local cdMult = 1
	local atkMult = 1
	if upgradeConfig and upgradeConfig.Get then
		local okC, valC = pcall(upgradeConfig.Get, LocalPlayer, "Cooldown")
		if okC and type(valC) == "number" then
			cdMult = valC
		end
		local okA, valA = pcall(upgradeConfig.Get, LocalPlayer, "Attack")
		if okA and type(valA) == "number" then
			atkMult = valA
		end
	end

	local weaponId, styleDef = self:getActiveWeaponStyle()

	-- 1. Legal Punch Cadence (ONLY when Fist or styleDef.Punches == true, exact ActionClient rule!)
	local shouldPunch = (weaponId == nil) or (styleDef ~= nil and styleDef.Punches == true)
	if shouldPunch then
		local trainConfig = Utils.getShared("TrainConfig")
		local baseCd = (trainConfig and trainConfig.PunchCooldown) or 0.35
		local punchGap = math.max(0.14, baseCd * atkMult)
		local punchRemote = Utils.getRemote("Punch")
		local fistBusy = tonumber(char:GetAttribute("FistBusy")) or 0
		if punchRemote and now >= fistBusy and (now - self.lastPunchAt) >= punchGap then
			self.lastPunchAt = now
			pcall(function()
				punchRemote:FireServer(planetId, hitPos)
			end)
		end
	end

	-- 2. Fist Skills (when user has Fist equipped: Weapon == nil)
	if self.config.AUTO_SKILLS and weaponId == nil then
		local fistSkill = Utils.getRemote("FistSkill")
		local fsc = Utils.getShared("FistSkillConfig")
		if fistSkill then
			local fistLv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_Fist")) or 1
			local lvById = (fsc and fsc.LevelById) or { Haki = 2, Storm = 3, Strike = 4 }
			local byId = (fsc and fsc.ById) or {}
			local fistBusy = tonumber(char:GetAttribute("FistBusy")) or 0

			if now >= fistBusy and now >= self.fistStrikeBusyUntil then
				-- Haki (x2.5 buff)
				local hakiReq = tonumber(lvById.Haki) or 2
				local hakiUntil = tonumber(LocalPlayer:GetAttribute("HakiUntil")) or 0
				local hakiCd = ((byId.Haki and byId.Haki.Cooldown) or 35) * cdMult
				if fistLv >= hakiReq and hakiUntil <= serverNow + 1 and (now - (self.skillCooldowns["Fist_Haki"] or 0)) >= hakiCd then
					self.skillCooldowns["Fist_Haki"] = now
					pcall(function()
						fistSkill:FireServer("Haki")
					end)
				else
					-- Storm
					local stormReq = tonumber(lvById.Storm) or 3
					local stormCd = ((byId.Storm and byId.Storm.Cooldown) or 14) * cdMult
					if fistLv >= stormReq and (now - (self.skillCooldowns["Fist_Storm"] or 0)) >= stormCd then
						self.skillCooldowns["Fist_Storm"] = now
						pcall(function()
							fistSkill:FireServer("Storm", planetId, hitPos)
						end)
					else
						-- Strike (Charge -> Strike)
						local strikeReq = tonumber(lvById.Strike) or 4
						local strikeCd = ((byId.Strike and byId.Strike.Cooldown) or 10) * cdMult
						local chargeTime = (byId.Strike and byId.Strike.Charge) or 0.65
						if fistLv >= strikeReq and (now - (self.skillCooldowns["Fist_Strike"] or 0)) >= strikeCd then
							self.skillCooldowns["Fist_Strike"] = now
							self.fistStrikeBusyUntil = now + chargeTime + 0.4
							pcall(function()
								fistSkill:FireServer("Charge")
							end)
							task.delay(chargeTime, function()
								if self.running then
									local fs = Utils.getRemote("FistSkill")
									if fs then
										pcall(function()
											fs:FireServer("Strike", planetId, hitPos)
										end)
									end
								end
							end)
						end
					end
				end
			end
		end
	end

	-- 3. Equipped Weapon Skills (exact WeaponClient contract — works for ALL weapons including Sukuna!)
	if self.config.AUTO_SKILLS and weaponId ~= nil and styleDef and type(styleDef.Abilities) == "table" and now >= self.channelBusyUntil then
		local weaponUse = Utils.getRemote("WeaponUse")
		local weaponAim = Utils.getRemote("WeaponAim")
		local weaponMenu = Utils.getShared("WeaponMenu")
		local weaponConfig = Utils.getShared("WeaponConfig")

		if weaponUse then
			local skillsOwned = #styleDef.Abilities
			if weaponMenu and weaponMenu.SkillsOwned then
				local okS, valS = pcall(weaponMenu.SkillsOwned, LocalPlayer, weaponId)
				if okS and type(valS) == "number" then
					skillsOwned = math.max(1, valS)
				end
			end

			-- Cast higher-index (stronger cooldown) skills first, then fall back to Slot 1 M1 attack!
			local maxIdx = math.min(skillsOwned, #styleDef.Abilities)
			for idx = maxIdx, 1, -1 do
				local ab = styleDef.Abilities[idx]
				if type(ab) == "table" and type(ab.Id) == "string" then
					local formOk = (ab.Form == nil) or (LocalPlayer:GetAttribute("SukunaForm") == ab.Form)
					if formOk then
						local cdKey = ab.CooldownKey or ab.Id
						local readyAt = 0
						if type(ab.ReadyAttribute) == "string" then
							readyAt = tonumber(LocalPlayer:GetAttribute(ab.ReadyAttribute)) or 0
						end
						local baseSkillCd = tonumber(ab.Cooldown) or 1.0
						if ab.SmallCooldown and LocalPlayer:GetAttribute("TitanForm") ~= true then
							baseSkillCd = tonumber(ab.SmallCooldown) or baseSkillCd
						end
						local effCd = math.max(0.25, baseSkillCd * cdMult)
						local localReady = (now - (self.skillCooldowns[cdKey] or 0)) >= effCd

						if serverNow >= readyAt and localReady then
							local pat = type(ab.Pattern) == "table" and ab.Pattern or {}
							local kind = pat.Kind

							-- Self-cast patterns: Form / Haki / Clone
							if kind == "Form" then
								-- Avoid re-toggling TitanForm off if already transformed
								if not (weaponId == "Titan" and LocalPlayer:GetAttribute("TitanForm") == true) then
									self.skillCooldowns[cdKey] = now
									pcall(function()
										weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
									end)
									break
								end
							elseif kind == "Haki" then
								self.skillCooldowns[cdKey] = now
								pcall(function()
									weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
								end)
								break
							elseif kind == "Clone" then
								local curClones = tonumber(LocalPlayer:GetAttribute("WukongClones")) or 0
								local maxClones = (weaponConfig and weaponConfig.Wukong and weaponConfig.Wukong.Clone and weaponConfig.Wukong.Clone.Max) or 3
								if curClones < maxClones then
									self.skillCooldowns[cdKey] = now
									pcall(function()
										weaponUse:FireServer(ab.Id, "", hrp.Position, Vector3.new(1, 0, 0))
									end)
									break
								end
							else
								-- Targeted ability (Cut, Web, Dice, Beam, Volley, Ray, Channel, etc.)
								local rightVec = baseRight
								if ab.Tilt then
									self.tiltSign = -self.tiltSign
									rightVec = (baseRight * self.tiltSign + baseUp * 0.55).Unit
								end
								self.skillCooldowns[cdKey] = now
								pcall(function()
									weaponUse:FireServer(ab.Id, planetId, hitPos, rightVec)
								end)

								-- Channel skill (e.g. WorldFlame): aim briefly then release cleanly
								if pat.Channel then
									local dur = math.clamp((tonumber(pat.Start) or 0.3) + (tonumber(pat.Duration) or 2.0), 0.8, 3.5)
									self.channelBusyUntil = now + dur
									local abId = ab.Id
									task.spawn(function()
										local tEnd = os.clock() + dur
										while self.running and os.clock() < tEnd do
											if weaponAim then
												pcall(function()
													weaponAim:FireServer(planetId, hitPos)
												end)
											end
											task.wait(0.25)
										end
										local wu = Utils.getRemote("WeaponUse")
										if wu then
											pcall(function()
												wu:FireServer(abId, "Release")
											end)
										end
									end)
								end
								break
							end
						end
					end
				end
			end
		end
	end

	-- 4. Dash Punch burst (when hovering at planet)
	local dashPunch = Utils.getRemote("DashPunch")
	if self.config.AUTO_DASH_PUNCH and dashPunch and (now - self.lastDashAt) >= 7.5 then
		self.lastDashAt = now
		local dir = (hitPos - hrp.Position)
		local unitDir = dir.Magnitude > 0.1 and dir.Unit or Vector3.new(0, 0, -1)
		pcall(function()
			dashPunch:FireServer("Charge")
			task.delay(0.18, function()
				if self.running then
					local dp = Utils.getRemote("DashPunch")
					if dp then
						pcall(function()
							dp:FireServer("Boost")
							dp:FireServer("Hit", planetId, hitPos, unitDir)
						end)
					end
				end
			end)
		end)
	end

	-- 5. Ship Orbital Cannon (Lv 3+) & Twin Turrets (Lv 5)
	if self.config.AUTO_ARTILLERY and (now - self.lastArtilleryAt) >= 5.0 then
		self.lastArtilleryAt = now
		local ship = Utils.getMyShip()
		local shipLv = self.orch:getShipLevel()
		local cannonFire = Utils.getRemote("CannonFire")
		local turretFire = Utils.getRemote("TurretFire")
		if ship and shipLv >= 3 and cannonFire then
			local readyAt = tonumber(ship:GetAttribute("CannonReadyAt")) or 0
			if serverNow >= readyAt then
				pcall(function()
					cannonFire:InvokeServer(planetId, hitPos)
				end)
			end
		end
		if ship and shipLv >= 5 and turretFire then
			local readyAt = tonumber(ship:GetAttribute("TurretReadyAt")) or 0
			if serverNow >= readyAt then
				pcall(function()
					turretFire:InvokeServer()
				end)
			end
		end
	end
end

function AutoCombat:shouldYieldToTrain()
	if not self.config.SMART_CYCLE then
		return false
	end
	local trainMod = self.orch.modules["train"]
	if not trainMod or not trainMod:isEnabled() then
		return false
	end
	local now = os.clock()
	local elapsed = now - self.cycleStart
	local limit = self.inCombatWindow and self.config.COMBAT_BURST_SEC or self.config.TRAIN_BURST_SEC
	if elapsed >= limit then
		self.inCombatWindow = not self.inCombatWindow
		self.cycleStart = now
	end
	return not self.inCombatWindow
end

function AutoCombat:stepLoop()
	if not self.config.ENABLED then
		self.orch:release("Combat")
		task.wait(0.4)
		return
	end

	if not self.orch:canRun("Combat", self.orch.PRIORITY.COMBAT) then
		self:setStatus("พักชั่วคราว (" .. self.orch:getOwnerLabel() .. ")")
		task.wait(0.35)
		return
	end

	if self:shouldYieldToTrain() then
		self.orch:release("Combat")
		local rem = math.max(0, self.config.TRAIN_BURST_SEC - (os.clock() - self.cycleStart))
		self:setStatus(string.format("สลับให้ซ้อมหมัด (%.0fs)", rem))
		task.wait(0.4)
		return
	end

	if not self.orch:claim("Combat", self.orch.PRIORITY.COMBAT) then
		task.wait(0.3)
		return
	end

	-- Make sure we are NOT stuck on TrainingBar before attacking
	self.orch:stopTrainingSafely()
	self.orch:equipStoneFor("Combat")

	-- Travel to target planet if Auto Travel is enabled
	local desired = self:getDesiredPlanet()
	local curPid = self.orch:getCurrentPlanetId()
	local shipTravel = Utils.getRemote("ShipTravel")
	if self.config.AUTO_TRAVEL and desired and desired.Id and curPid ~= desired.Id and shipTravel then
		local now = os.clock()
		if (now - self.lastTravelAt) >= 4.0 then
			self.lastTravelAt = now
			self:setStatus("กำลังวาร์ปยานไปดาว " .. tostring(desired.Name or desired.Id) .. "...")
			pcall(function()
				shipTravel:InvokeServer(desired.Id)
			end)
			task.wait(1.0)
			return
		end
	end

	local preferId = desired and desired.Id or curPid
	local planetObj, pid, center, radius = self:findLoadedPlanet(preferId)
	if not planetObj or not pid or not center or not radius then
		self:setStatus("รอดาวโหลด / เกิดใหม่...")
		task.wait(0.45)
		return
	end

	-- Raycast live rock surface + hover right in front of the rock so server accepts 100% of hits & skills!
	local hitPos, approachDir = self:raycastPlanetRock(center, radius, false)
	self:positionAtRock(center, radius, hitPos, approachDir)
	self:fireCombatSuite(pid, hitPos)

	local hp = tonumber(planetObj:GetAttribute("Health")) or 0
	local hpMax = tonumber(planetObj:GetAttribute("HealthMax")) or 1
	local pct = math.clamp((hp / math.max(1, hpMax)) * 100, 0, 100)
	local wName = tostring(LocalPlayer:GetAttribute("Weapon") or "Fist")
	self:setStatus(string.format("ตีดาว %s (HP %.0f%%) · ใช้ %s", pid, pct, wName))
	task.wait(0.16)
end

function AutoCombat:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState then
		self.orch:release("Combat")
		self:setStatus("ปิดอยู่")
	else
		self.cycleStart = os.clock()
		self.inCombatWindow = true
		self:setStatus("กำลังบินไปประชิดดาว...")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoCombat:isEnabled()
	return self.config.ENABLED
end

function AutoCombat:mountTab(page, palette, onStateChanged)
	self.onChangeCallback = onStateChanged
	local make = Utils.make

	local card = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = palette.Card,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	make("UIStroke", { Color = palette.Stroke, Thickness = 1 }, card)

	local targetLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		Font = Enum.Font.GothamBold,
		Text = "Target: - · Weapon: Fist (เลือกเอง)",
		TextSize = 11,
		TextColor3 = palette.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 22),
		Font = Enum.Font.GothamBold,
		Text = self.statusText,
		TextSize = 12,
		TextColor3 = palette.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local toggleBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 38),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = make("UIStroke", { Color = palette.Stroke, Thickness = 1.2 }, toggleBtn)

	local r1 = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r1)
	local travelBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, travelBtn)
	local modeBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.Gold }, r1)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, modeBtn)

	local r2 = make("Frame", { LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r2)
	local skillBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, skillBtn)
	local dashBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r2)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, dashBtn)

	local r3 = make("Frame", { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, page)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, r3)
	local artBtn = make("TextButton", { LayoutOrder = 1, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, artBtn)
	local returnBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BackgroundColor3 = palette.BtnAlt, BorderSizePixel = 0, Font = Enum.Font.GothamBold, Text = "🚀 กลับยานตอนนี้", TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, returnBtn)

	local cycleBtn = make("TextButton", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 28),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = palette.TextMain,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, cycleBtn)

	make("TextLabel", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Font = Enum.Font.Gotham,
		Text = "บินประชิดผิวดาวจริง + ยิง Raycast ตามแกนดาว + กดสกิลอาวุธที่คุณสวมอยู่ให้ครบทุกช่อง (ไม่สลับอาวุธของคุณ)",
		TextSize = 10,
		TextColor3 = palette.TextSub,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, travelBtn.Activated:Connect(function()
		self.config.AUTO_TRAVEL = not self.config.AUTO_TRAVEL
		onStateChanged()
	end))
	table.insert(self.connections, modeBtn.Activated:Connect(function()
		local order = { "Push", "Farm", "Stay" }
		local idx = table.find(order, self.config.TRAVEL_MODE) or 1
		self.config.TRAVEL_MODE = order[(idx % #order) + 1]
		onStateChanged()
	end))
	table.insert(self.connections, skillBtn.Activated:Connect(function()
		self.config.AUTO_SKILLS = not self.config.AUTO_SKILLS
		onStateChanged()
	end))
	table.insert(self.connections, dashBtn.Activated:Connect(function()
		self.config.AUTO_DASH_PUNCH = not self.config.AUTO_DASH_PUNCH
		onStateChanged()
	end))
	table.insert(self.connections, artBtn.Activated:Connect(function()
		self.config.AUTO_ARTILLERY = not self.config.AUTO_ARTILLERY
		onStateChanged()
	end))
	table.insert(self.connections, returnBtn.Activated:Connect(function()
		Utils.returnToMyShip()
	end))
	table.insert(self.connections, cycleBtn.Activated:Connect(function()
		self.config.SMART_CYCLE = not self.config.SMART_CYCLE
		onStateChanged()
	end))

	return function()
		local desired = self:getDesiredPlanet()
		local dName = desired and tostring(desired.Name or desired.Id) or "-"
		local pc = Utils.getShared("PlanetConfig")
		local recPwr = (desired and pc and pc.Recommended) and tonumber(pc.Recommended[desired.Id]) or nil
		local recTxt = recPwr and (" (Rec " .. Utils.fmtNum(recPwr) .. ")") or ""
		local wName = tostring(LocalPlayer:GetAttribute("Weapon") or "Fist")
		targetLbl.Text = string.format("Target: %s%s · %s · %s", dName, recTxt, wName, self.config.TRAVEL_MODE)
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = palette.On
			toggleStroke.Color = palette.OnBright
			toggleBtn.Text = "● Auto Combat & Planets: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = palette.Off
			toggleStroke.Color = palette.OffBright
			toggleBtn.Text = "○ Auto Combat & Planets: ปิดอยู่"
		end

		travelBtn.BackgroundColor3 = self.config.AUTO_TRAVEL and palette.AccentDim or palette.BtnAlt
		travelBtn.Text = self.config.AUTO_TRAVEL and "วาร์ปดาวอัตโนมัติ: เปิด" or "วาร์ปดาว: ปิด"
		modeBtn.Text = "โหมดดาว: " .. self.config.TRAVEL_MODE

		skillBtn.BackgroundColor3 = self.config.AUTO_SKILLS and palette.AccentDim or palette.BtnAlt
		skillBtn.Text = self.config.AUTO_SKILLS and "กดสกิลอาวุธที่ใส่: เปิด" or "กดสกิลอาวุธ: ปิด"

		dashBtn.BackgroundColor3 = self.config.AUTO_DASH_PUNCH and palette.AccentDim or palette.BtnAlt
		dashBtn.Text = self.config.AUTO_DASH_PUNCH and "Dash Punch: เปิด" or "Dash Punch: ปิด"

		artBtn.BackgroundColor3 = self.config.AUTO_ARTILLERY and palette.AccentDim or palette.BtnAlt
		artBtn.Text = self.config.AUTO_ARTILLERY and "ปืนใหญ่/Turret: เปิด" or "ปืนใหญ่/Turret: ปิด"

		cycleBtn.BackgroundColor3 = self.config.SMART_CYCLE and palette.AccentDim or palette.BtnAlt
		cycleBtn.Text = self.config.SMART_CYCLE and "สลับรอบ ตีดาว ↔ ซ้อมหมัด อัตโนมัติ: เปิด" or "ตีดาวต่อเนื่อง (ไม่สลับซ้อม): เปิด"
	end
end

function AutoCombat:start()
	if self.running then
		return
	end
	self.running = true
	self.loopThread = task.spawn(function()
		while self.running do
			local ok, err = pcall(function()
				self:stepLoop()
			end)
			if not ok then
				warn("[AutoCombat] " .. tostring(err))
				task.wait(1)
			end
		end
	end)
end

function AutoCombat:destroy()
	self.running = false
	self.orch:release("Combat")
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoCombat
