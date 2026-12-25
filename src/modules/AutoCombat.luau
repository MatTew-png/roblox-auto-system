--[[
	AutoCombat Module v3.1 — Executor-Safe & Non-Blocking (Destroy Planets for Powers)
	- Attacks active target planet using verified remotes:
	  Remotes.Punch, Remotes.WeaponUse, Remotes.FistSkill ("Haki"/"Storm"),
	  Remotes.DashPunch ("Charge"/"Boost"/"Hit"), Remotes.CannonFire, Remotes.TurretFire
	- Auto ShipTravel ("Push" next un-obliterated planet, "Farm" highest unlocked, or "Stay")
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
	AUTO_FIST_HAKI = true,
	AUTO_DASH_PUNCH = true,
	AUTO_ARTILLERY = true,
	AUTO_EQUIP_BEST = false,
	SMART_CYCLE = true,
	COMBAT_BURST_SEC = 18,
	TRAIN_BURST_SEC = 14,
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

	return setmetatable({
		orch = orchestrator,
		config = cfg,
		lastPunchAt = 0,
		lastDashAt = 0,
		lastTravelAt = 0,
		lastEquipCheck = 0,
		lastArtilleryAt = 0,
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
	local _, _, highestUnlocked, nextUnoblit = self.orch:getPlanetProgress()
	if self.config.TRAVEL_MODE == "Push" then
		return nextUnoblit or highestUnlocked
	elseif self.config.TRAVEL_MODE == "Farm" then
		return highestUnlocked
	end
	local curId = self.orch:getCurrentPlanetId()
	local pc = Utils.getShared("PlanetConfig")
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

function AutoCombat:computeHitPoint(center, radius)
	local _, _, hrp = Utils.getCharParts()
	if not hrp then
		return center + Vector3.new(0, radius, 0)
	end
	local dir = hrp.Position - center
	if dir.Magnitude < 1 then
		return center + Vector3.new(0, radius, 0)
	end
	return center + dir.Unit * math.max(4, radius - 2)
end

function AutoCombat:tryEquipBestWeapon()
	local weaponAction = Utils.getRemote("WeaponAction")
	local weaponConfig = Utils.getShared("WeaponConfig")
	local weaponMenu = Utils.getShared("WeaponMenu")
	if not self.config.AUTO_EQUIP_BEST or not weaponAction or not weaponConfig or not weaponMenu then
		return
	end
	local now = os.clock()
	if (now - self.lastEquipCheck) < 6.0 then
		return
	end
	self.lastEquipCheck = now

	local styles = weaponConfig.Styles
	local rarityById = weaponConfig.RarityById
	if type(styles) ~= "table" or type(rarityById) ~= "table" then
		return
	end

	local bestId = nil
	local bestScore = -1
	for _, st in ipairs(styles) do
		local lv = 0
		if weaponMenu.LevelOf then
			local okL, val = pcall(weaponMenu.LevelOf, LocalPlayer, st.Id)
			if okL and type(val) == "number" then
				lv = val
			end
		else
			lv = tonumber(LocalPlayer:GetAttribute("WeaponLevel_" .. tostring(st.Id))) or 0
		end
		if type(lv) == "number" and lv >= 1 then
			local rInfo = rarityById[st.Rarity]
			local rOrder = (rInfo and type(rInfo.Order) == "number") and rInfo.Order or 0
			local score = rOrder * 100 + lv
			if score > bestScore then
				bestScore = score
				bestId = st.Id
			end
		end
	end

	if bestId and LocalPlayer:GetAttribute("Weapon") ~= bestId then
		pcall(function()
			weaponAction:InvokeServer("Equip", bestId)
		end)
	end
end

function AutoCombat:fireCombatSuite(planetId, hitPos)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local _, _, hrp = Utils.getCharParts()
	local rightVec = hrp and hrp.CFrame.RightVector or Vector3.new(1, 0, 0)
	local curWeapon = LocalPlayer:GetAttribute("Weapon")

	-- 1. Legal Punch Cadence
	local trainConfig = Utils.getShared("TrainConfig")
	local upgradeConfig = Utils.getShared("UpgradeConfig")
	local baseCd = (trainConfig and trainConfig.PunchCooldown) or 0.35
	local atkMult = 1
	if upgradeConfig and upgradeConfig.Get then
		local okM, val = pcall(upgradeConfig.Get, LocalPlayer, "Attack")
		if okM and type(val) == "number" then
			atkMult = val
		end
	end
	local punchGap = math.max(0.14, baseCd * atkMult)
	local punchRemote = Utils.getRemote("Punch")
	if punchRemote and (now - self.lastPunchAt) >= punchGap then
		self.lastPunchAt = now
		pcall(function()
			punchRemote:FireServer(planetId, hitPos)
		end)
	end

	-- 2. Fist Skills (Haki x2.5 buff + Storm) when using Fist
	local fistSkill = Utils.getRemote("FistSkill")
	if self.config.AUTO_FIST_HAKI and fistSkill and curWeapon == nil then
		local hakiUntil = tonumber(LocalPlayer:GetAttribute("HakiUntil")) or 0
		if hakiUntil <= serverNow + 1 and (now - (self.skillCooldowns["Haki"] or 0)) >= 8 then
			self.skillCooldowns["Haki"] = now
			pcall(function()
				fistSkill:FireServer("Haki")
			end)
		end
		if (now - (self.skillCooldowns["Storm"] or 0)) >= 12 then
			self.skillCooldowns["Storm"] = now
			pcall(function()
				fistSkill:FireServer("Storm", planetId, hitPos)
			end)
		end
	end

	-- 3. Equipped Weapon Abilities (WeaponUse)
	local weaponUse = Utils.getRemote("WeaponUse")
	local weaponConfig = Utils.getShared("WeaponConfig")
	local weaponMenu = Utils.getShared("WeaponMenu")
	if self.config.AUTO_SKILLS and weaponUse and type(curWeapon) == "string" and weaponConfig and type(weaponConfig.Styles) == "table" then
		for _, st in ipairs(weaponConfig.Styles) do
			if st.Id == curWeapon and type(st.Abilities) == "table" then
				local skillsOwned = #st.Abilities
				if weaponMenu and weaponMenu.SkillsOwned then
					local okS, val = pcall(weaponMenu.SkillsOwned, LocalPlayer, curWeapon)
					if okS and type(val) == "number" then
						skillsOwned = val
					end
				end
				for idx, ab in ipairs(st.Abilities) do
					if idx <= skillsOwned and type(ab.Id) == "string" then
						if ab.Form == nil or LocalPlayer:GetAttribute("SukunaForm") == ab.Form then
							local readyAt = 0
							if type(ab.ReadyAttribute) == "string" then
								readyAt = tonumber(LocalPlayer:GetAttribute(ab.ReadyAttribute)) or 0
							end
							local cd = math.max(0.8, tonumber(ab.Cooldown) or 4)
							local localReady = (now - (self.skillCooldowns[ab.Id] or 0)) >= cd
							if serverNow >= readyAt and localReady then
								self.skillCooldowns[ab.Id] = now
								pcall(function()
									weaponUse:FireServer(ab.Id, planetId, hitPos, rightVec)
								end)
								break
							end
						end
					end
				end
				break
			end
		end
	end

	-- 4. Dash Punch burst
	local dashPunch = Utils.getRemote("DashPunch")
	if self.config.AUTO_DASH_PUNCH and dashPunch and (now - self.lastDashAt) >= 7.5 then
		self.lastDashAt = now
		local dir = hrp and (hitPos - hrp.Position).Unit or Vector3.new(0, 0, -1)
		pcall(function()
			dashPunch:FireServer("Charge")
			task.delay(0.18, function()
				if self.running then
					local dp = Utils.getRemote("DashPunch")
					if dp then
						pcall(function()
							dp:FireServer("Boost")
							dp:FireServer("Hit", planetId, hitPos, dir)
						end)
					end
				end
			end)
		end)
	end

	-- 5. Ship Orbital Cannon (Lv 3+) & Twin Turrets (Lv 5)
	if self.config.AUTO_ARTILLERY and (now - self.lastArtilleryAt) >= 4.0 then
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

	self.orch:equipStoneFor("Combat")
	self:tryEquipBestWeapon()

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
			task.wait(1.2)
			return
		end
	end

	local preferId = desired and desired.Id or curPid
	local planetObj, pid, center, radius = self:findLoadedPlanet(preferId)
	if not planetObj or not pid or not center or not radius then
		self:setStatus("รอดาวโหลด / เกิดใหม่...")
		task.wait(0.5)
		return
	end

	local hitPos = self:computeHitPoint(center, radius)
	self:fireCombatSuite(pid, hitPos)

	local hp = tonumber(planetObj:GetAttribute("Health")) or 0
	local hpMax = tonumber(planetObj:GetAttribute("HealthMax")) or 1
	local pct = math.clamp((hp / math.max(1, hpMax)) * 100, 0, 100)
	self:setStatus(string.format("กำลังตีดาว %s (HP %.0f%%)", pid, pct))
	task.wait(0.22)
end

function AutoCombat:setEnabled(nextState)
	self.config.ENABLED = nextState
	if not nextState then
		self.orch:release("Combat")
		self:setStatus("ปิดอยู่")
	else
		self.cycleStart = os.clock()
		self.inCombatWindow = true
		self:setStatus("กำลังเล็งเป้าหมายดาว...")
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
		Text = "Target: - · Mode: Push",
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
	local equipBtn = make("TextButton", { LayoutOrder = 2, Size = UDim2.new(0.5, -3, 1, 0), BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = palette.TextMain }, r3)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, equipBtn)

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
		self.config.AUTO_FIST_HAKI = self.config.AUTO_SKILLS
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
	table.insert(self.connections, equipBtn.Activated:Connect(function()
		self.config.AUTO_EQUIP_BEST = not self.config.AUTO_EQUIP_BEST
		onStateChanged()
	end))
	table.insert(self.connections, cycleBtn.Activated:Connect(function()
		self.config.SMART_CYCLE = not self.config.SMART_CYCLE
		onStateChanged()
	end))

	return function()
		local desired = self:getDesiredPlanet()
		local dName = desired and tostring(desired.Name or desired.Id) or "-"
		local wName = tostring(LocalPlayer:GetAttribute("Weapon") or "Fist")
		targetLbl.Text = string.format("Target: %s · Weapon: %s · Mode: %s", dName, wName, self.config.TRAVEL_MODE)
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
		skillBtn.Text = self.config.AUTO_SKILLS and "สกิล + Haki: เปิด" or "สกิล + Haki: ปิด"

		dashBtn.BackgroundColor3 = self.config.AUTO_DASH_PUNCH and palette.AccentDim or palette.BtnAlt
		dashBtn.Text = self.config.AUTO_DASH_PUNCH and "Dash Punch: เปิด" or "Dash Punch: ปิด"

		artBtn.BackgroundColor3 = self.config.AUTO_ARTILLERY and palette.AccentDim or palette.BtnAlt
		artBtn.Text = self.config.AUTO_ARTILLERY and "ปืนใหญ่/Turret: เปิด" or "ปืนใหญ่/Turret: ปิด"

		equipBtn.BackgroundColor3 = self.config.AUTO_EQUIP_BEST and palette.AccentDim or palette.BtnAlt
		equipBtn.Text = self.config.AUTO_EQUIP_BEST and "ใส่อาวุธแรงสุด: เปิด" or "ใส่อาวุธแรงสุด: ปิด"

		cycleBtn.BackgroundColor3 = self.config.SMART_CYCLE and palette.AccentDim or palette.BtnAlt
		cycleBtn.Text = self.config.SMART_CYCLE and "สลับรอบ ตีดาว ↔ ซ้อมหมัด อัตโนมัติ: เปิด" or "ตีดาวอย่างเดียว (ไม่สลับซ้อม): เปิด"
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
