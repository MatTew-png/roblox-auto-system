--[[
	WeaponCatalog v5.0 — Complete Built-in 23-Weapon & Ability Catalog (v2 Update Ready!)
	Extracted directly from ReplicatedStorage.Shared.WeaponConfig + WorldEaterConfig + GojoConfig + SukunaConfig + GodzillaConfig + GenesisConfig + KrampusBeastConfig.
	Guarantees 100% accurate skill casting & Mastery detection even on executors where `require(ReplicatedStorage.Shared.WeaponConfig)` fails!
]]

local WeaponCatalog = {}

WeaponCatalog.RARITY_ORDER = {
	Common = 0,
	Rare = 1,
	Epic = 2,
	Legendary = 3,
	Mythic = 4,
	Celestial = 5,
	Planetary = 6,
	Divine = 7,
	Transcendent = 8,
}

WeaponCatalog.MASTERY_GOALS = {
	Rare = { 11, 17, 25, 34 },
	Epic = { 11, 17, 25, 34 },
	Legendary = { 11, 17, 25, 34 },
	Mythic = { 17, 25, 34 },
	Celestial = { 25, 34 },
	Planetary = { 34 },
	Divine = { 34 },
	Transcendent = { 34 },
}

WeaponCatalog.MASTERY_START = {}

-- Complete 23-weapon ability catalog (exact IDs, Levels, Cooldowns, Kinds, Tilt, Channel, ReadyAttribute)
WeaponCatalog.ById = {
	Shrine = {
		Id = "Shrine", Rarity = "Rare", Punches = false,
		Abilities = {
			{ Id = "Dismantle", Level = 1, Cooldown = 0.9, Kind = "Cut", Tilt = true },
			{ Id = "Spiderweb", Level = 2, Cooldown = 14, Kind = "Web" },
			{ Id = "Cleave", Level = 3, Cooldown = 22, Kind = "Dice" },
			{ Id = "WorldCut", Level = 4, Cooldown = 60, Kind = "Cut", Tilt = true },
		},
	},
	PeppermintCane = {
		Id = "PeppermintCane", Rarity = "Rare", Punches = false,
		Abilities = {
			{ Id = "CaneSwing", Level = 1, Cooldown = 0.45, Kind = "Scoop" },
			{ Id = "PeppermintSaw", Level = 2, Cooldown = 14, Kind = "Arc" },
			{ Id = "SugarShatter", Level = 3, Cooldown = 30, Kind = "Quake" },
		},
	},
	Quake = {
		Id = "Quake", Rarity = "Epic", Punches = true,
		Abilities = {
			{ Id = "GroundPound", Level = 1, Cooldown = 16, Kind = "Quake" },
			{ Id = "QuakeBall", Level = 2, Cooldown = 28, Kind = "Shock" },
			{ Id = "WorldCrush", Level = 3, Cooldown = 80, Kind = "Quake" },
		},
	},
	Arsenal = {
		Id = "Arsenal", Rarity = "Epic", Punches = false,
		Abilities = {
			{ Id = "TwinPistols", Level = 1, Cooldown = 0.3, Kind = "Volley" },
			{ Id = "EmpBomb", Level = 2, Cooldown = 16, Kind = "Volley" },
			{ Id = "DroneEscort", Level = 3, Cooldown = 40, Kind = "Escort" },
			{ Id = "Mothership", Level = 4, Cooldown = 80, Kind = "Volley" },
		},
	},
	Light = {
		Id = "Light", Rarity = "Epic", Punches = true,
		Abilities = {
			{ Id = "LightRay", Level = 1, Cooldown = 12, Kind = "Ray" },
			{ Id = "Bombardment", Level = 2, Cooldown = 24, Kind = "Volley" },
			{ Id = "TimeStopRush", Level = 3, Cooldown = 40, Kind = "Volley" },
			{ Id = "LightNeedle", Level = 4, Cooldown = 80, Kind = "Crater" },
		},
	},
	GumballBlaster = {
		Id = "GumballBlaster", Rarity = "Legendary", Punches = false,
		Abilities = {
			{ Id = "GumballShot", Level = 1, Cooldown = 0.22, Kind = "Hop" },
			{ Id = "Jawbreaker", Level = 2, Cooldown = 18, Kind = "Hop" },
			{ Id = "BubbleBomb", Level = 3, Cooldown = 20, Kind = "Crater" },
		},
	},
	Summoner = {
		Id = "Summoner", Rarity = "Legendary", Punches = false,
		Abilities = {
			{ Id = "ZapDrones", Level = 1, Cooldown = 1.0, Kind = "Volley" },
			{ Id = "HiveBurrowers", Level = 2, Cooldown = 24, Kind = "Drill" },
			{ Id = "AbductorSaucer", Level = 3, Cooldown = 40, Kind = "Beam" },
			{ Id = "RiftTentacles", Level = 4, Cooldown = 56, Kind = "Volley" },
			{ Id = "DevourerWorm", Level = 5, Cooldown = 120, Kind = "Through" },
		},
	},
	StrikeShip = {
		Id = "StrikeShip", Rarity = "Legendary", Punches = false,
		Abilities = {
			{ Id = "TwinTurrets", Level = 1, Cooldown = 0.22, Kind = "Volley" },
			{ Id = "CuttingLaser", Level = 2, Cooldown = 10, Kind = "Line" },
			{ Id = "MissileSwarm", Level = 3, Cooldown = 16, Kind = "Volley" },
			{ Id = "DrillTorpedo", Level = 4, Cooldown = 28, Kind = "Drill" },
			{ Id = "IonLance", Level = 5, Cooldown = 70, Kind = "Drill" },
		},
	},
	Gravity = {
		Id = "Gravity", Rarity = "Mythic", Punches = false,
		Abilities = {
			{ Id = "ChunkThrow", Level = 1, Cooldown = 3.0, Kind = "Throw" },
			{ Id = "BoulderRain", Level = 2, Cooldown = 20, Kind = "Volley" },
			{ Id = "TornadoDrill", Level = 3, Cooldown = 32, Kind = "Bore" },
			{ Id = "GiantMeteor", Level = 4, Cooldown = 52, Kind = "Crater" },
			{ Id = "BlackHole", Level = 5, Cooldown = 100, Kind = "Consume" },
		},
	},
	Wukong = {
		Id = "Wukong", Rarity = "Celestial", Punches = false,
		Abilities = {
			{ Id = "RuyiStaff", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "Somersault", Level = 2, Cooldown = 20, Kind = "Hop" },
			{ Id = "Boomerang", Level = 3, Cooldown = 16, Kind = "Boomerang" },
			{ Id = "Furnace", Level = 4, Cooldown = 24, Kind = "Bagua" },
			{ Id = "HairClones", Level = 5, Cooldown = 40, Kind = "Clone" },
			{ Id = "HeavenStaff", Level = 6, Cooldown = 120, Kind = "Topple" },
		},
	},
	Phoenix = {
		Id = "Phoenix", Rarity = "Celestial", Punches = false,
		Abilities = {
			{ Id = "FeatherDart", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "FeatherStorm", Level = 2, Cooldown = 16, Kind = "Volley" },
			{ Id = "WingSweep", Level = 3, Cooldown = 20, Kind = "Arc" },
			{ Id = "PhoenixDive", Level = 4, Cooldown = 24, Kind = "Trench" },
			{ Id = "PhoenixSigil", Level = 5, Cooldown = 40, Kind = "Sigil" },
			{ Id = "RebirthNova", Level = 6, Cooldown = 120, Kind = "Shock" },
		},
	},
	KrampusScythe = {
		Id = "KrampusScythe", Rarity = "Celestial", Punches = false,
		Abilities = {
			{ Id = "ReapingSwipe", Level = 1, Cooldown = 0.4, Kind = "Arc" },
			{ Id = "WhirlwindHarvest", Level = 2, Cooldown = 16, Kind = "Sigil" },
			{ Id = "ReapersFlurry", Level = 3, Cooldown = 22, Kind = "Sigil" },
			{ Id = "ScytheRain", Level = 4, Cooldown = 50, Kind = "Sigil" },
		},
	},
	GalaxyImpact = {
		Id = "GalaxyImpact", Rarity = "Mythic", Punches = true,
		Abilities = {
			{ Id = "StarShot", Level = 1, Cooldown = 12, Kind = "Volley" },
			{ Id = "StarStorm", Level = 2, Cooldown = 24, Kind = "Storm" },
			{ Id = "GalaxyHaki", Level = 3, Cooldown = 120, Kind = "Haki" },
			{ Id = "GalaxyCrash", Level = 4, Cooldown = 80, Kind = "Shock" },
		},
	},
	ShakeTheWorld = {
		Id = "ShakeTheWorld", Rarity = "Planetary", Punches = false,
		Abilities = {
			{ Id = "TremorPunch", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "SeismicSmash", Level = 2, Cooldown = 16, Kind = "Quake" },
			{ Id = "TremorCrush", Level = 3, Cooldown = 20, Kind = "Consume" },
			{ Id = "FaultRing", Level = 4, Cooldown = 24, Kind = "Sigil" },
			{ Id = "WorldShake", Level = 5, Cooldown = 40, Kind = "Sigil" },
			{ Id = "StoneTsunami", Level = 6, Cooldown = 120, Kind = "Waves" },
		},
	},
	StealthBomber = {
		Id = "StealthBomber", Rarity = "Mythic", Punches = false,
		Abilities = {
			{ Id = "SmartBombs", Level = 1, Cooldown = 0.4, Kind = "Volley" },
			{ Id = "CarpetBombing", Level = 2, Cooldown = 16, Kind = "Bombs" },
			{ Id = "ClusterStorm", Level = 3, Cooldown = 20, Kind = "Bombs" },
			{ Id = "BunkerBuster", Level = 4, Cooldown = 24, Kind = "Buster" },
			{ Id = "GhostPass", Level = 5, Cooldown = 40, Kind = "Trench" },
			{ Id = "Blackout", Level = 6, Cooldown = 120, Kind = "Bombs" },
		},
	},
	HeavenlySage = {
		Id = "HeavenlySage", Rarity = "Divine", Punches = false,
		Abilities = {
			{ Id = "StaffVolley", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "Vanguard", Level = 2, Cooldown = 16, Kind = "Bombs" },
			{ Id = "Leverage", Level = 3, Cooldown = 20, Kind = "Sigil" },
			{ Id = "SageNeedle", Level = 4, Cooldown = 24, Kind = "Buster" },
			{ Id = "HundredThousand", Level = 5, Cooldown = 40, Kind = "Bombs" },
			{ Id = "EqualToHeaven", Level = 6, Cooldown = 120, Kind = "Through" },
		},
	},
	Titan = {
		Id = "Titan", Rarity = "Planetary", Punches = false,
		Abilities = {
			{ Id = "TitanPunch", Level = 1, Cooldown = 1.2, Kind = "Volley" },
			{ Id = "TitanForm", Level = 1, Cooldown = 1.0, Kind = "Form" },
			{ Id = "FingerFlick", Level = 2, Cooldown = 16, Kind = "Scoop" },
			{ Id = "Handprint", Level = 3, Cooldown = 20, Kind = "Sigil" },
			{ Id = "TitanStride", Level = 4, Cooldown = 24, Kind = "Hop" },
			{ Id = "MoonHammer", Level = 5, Cooldown = 40, Kind = "Crater" },
			{ Id = "CrushingGrip", Level = 6, Cooldown = 120, Kind = "Grip" },
		},
	},
	WorldEater = {
		Id = "WorldEater", Rarity = "Divine", Punches = false,
		Abilities = {
			{ Id = "WorldBite", Level = 1, Cooldown = 0.4, Kind = "Crater" },
			{ Id = "WorldFlame", Level = 2, Cooldown = 16, Kind = "Ray", Channel = true },
			{ Id = "CoreBreach", Level = 3, Cooldown = 24, Kind = "CoreBreach" },
			{ Id = "Ouroboros", Level = 4, Cooldown = 90, Kind = "Ouroboros" },
		},
	},
	Gojo = {
		Id = "Gojo", Rarity = "Divine", Punches = false,
		Abilities = {
			{ Id = "LimitlessStrikes", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "GojoBlue", Level = 2, Cooldown = 16, Kind = "Ray" },
			{ Id = "GojoRed", Level = 3, Cooldown = 20, Kind = "Shock" },
			{ Id = "LimitlessRush", Level = 4, Cooldown = 24, Kind = "Hop" },
			{ Id = "HollowPurple", Level = 5, Cooldown = 40, Kind = "Through" },
			{ Id = "UnlimitedVoid", Level = 6, Cooldown = 120, Kind = "Storm" },
		},
	},
	Godzilla = {
		Id = "Godzilla", Rarity = "Divine", Punches = false,
		Abilities = {
			{ Id = "ClawCombo", Level = 1, Cooldown = 0.45, Kind = "ClawPit" },
			{ Id = "AtomicBreath", Level = 2, Cooldown = 13, Kind = "Ray" },
			{ Id = "KingsRoar", Level = 3, Cooldown = 20, Kind = "RoarFan" },
			{ Id = "DorsalCrossfire", Level = 4, Cooldown = 45, Kind = "DorsalGrid" },
		},
	},
	Genesis = {
		Id = "Genesis", Rarity = "Transcendent", Punches = false,
		Abilities = {
			{ Id = "StandRush", Level = 1, Cooldown = 0.35, Kind = "Volley" },
			{ Id = "LightspeedCut", Level = 2, Cooldown = 16, Kind = "Sigil" },
			{ Id = "KnifeRain", Level = 3, Cooldown = 20, Kind = "Sigil" },
			{ Id = "Midnight", Level = 4, Cooldown = 24, Kind = "Sigil" },
			{ Id = "EndlessDays", Level = 5, Cooldown = 40, Kind = "Arc" },
			{ Id = "UniverseReset", Level = 6, Cooldown = 120, Kind = "Storm" },
		},
	},
	KrampusBeast = {
		Id = "KrampusBeast", Rarity = "Transcendent", Punches = false,
		Abilities = {
			{ Id = "KrampusMaul", Level = 1, Cooldown = 0.45, Kind = "Maul" },
			{ Id = "ChainHaul", Level = 2, Cooldown = 13, Kind = "Trench" },
			{ Id = "IceSpines", Level = 3, Cooldown = 18, Kind = "Spines" },
			{ Id = "CrushingChains", Level = 4, Cooldown = 24, Kind = "Bind" },
			{ Id = "WreckingBall", Level = 5, Cooldown = 40, Kind = "Flail" },
			{ Id = "DeadOfWinter", Level = 6, Cooldown = 120, Kind = "Crater" },
		},
	},
	Sukuna = {
		Id = "Sukuna", Rarity = "Transcendent", Punches = false,
		Forms = {
			[1] = {
				Id = "Sukuna", Punches = false,
				Abilities = {
					{ Id = "RoyalSlash", Level = 1, Form = 1, Cooldown = 0.4, CooldownKey = "SukunaSlot1", Kind = "Regalia" },
					{ Id = "RoyalCross", Level = 2, Form = 1, Cooldown = 10, CooldownKey = "SukunaSlot2", Kind = "Regalia" },
					{ Id = "ThousandCuts", Level = 3, Form = 1, Cooldown = 15, CooldownKey = "SukunaSlot3", Kind = "Regalia" },
					{ Id = "RoyalSever", Level = 4, Form = 1, Cooldown = 30, CooldownKey = "SukunaSlot4", Kind = "Regalia" },
					{ Id = "Fuga", Level = 5, Cooldown = 60, CooldownKey = "SukunaSlot5", ReadyAttribute = "SukunaOpenReady", Kind = "Regalia" },
					{ Id = "MalevolentShrine", Level = 5, Cooldown = 120, ReadyAttribute = "SukunaDomainReady", Kind = "Regalia" },
				},
			},
			[2] = {
				Id = "Sukuna", Punches = false,
				Abilities = {
					{ Id = "ArcSpark", Level = 1, Form = 2, Cooldown = 0.4, CooldownKey = "SukunaSlot1", Kind = "Regalia" },
					{ Id = "SkyBolt", Level = 2, Form = 2, Cooldown = 10, CooldownKey = "SukunaSlot2", Kind = "Regalia" },
					{ Id = "ForkedPath", Level = 3, Form = 2, Cooldown = 15, CooldownKey = "SukunaSlot3", Kind = "Regalia" },
					{ Id = "SkyVerdict", Level = 4, Form = 2, Cooldown = 30, CooldownKey = "SukunaSlot4", Kind = "Regalia" },
					{ Id = "Fuga", Level = 5, Cooldown = 60, CooldownKey = "SukunaSlot5", ReadyAttribute = "SukunaOpenReady", Kind = "Regalia" },
					{ Id = "MalevolentShrine", Level = 5, Cooldown = 120, ReadyAttribute = "SukunaDomainReady", Kind = "Regalia" },
				},
			},
			[3] = {
				Id = "Sukuna", Punches = false,
				Abilities = {
					{ Id = "EmberPoint", Level = 1, Form = 3, Cooldown = 0.4, CooldownKey = "SukunaSlot1", Kind = "Regalia" },
					{ Id = "FurnaceThrust", Level = 2, Form = 3, Cooldown = 10, CooldownKey = "SukunaSlot2", Kind = "Regalia" },
					{ Id = "CinderWheel", Level = 3, Form = 3, Cooldown = 15, CooldownKey = "SukunaSlot3", Kind = "Regalia" },
					{ Id = "Threefold", Level = 4, Form = 3, Cooldown = 30, CooldownKey = "SukunaSlot4", Kind = "Regalia" },
					{ Id = "Fuga", Level = 5, Cooldown = 60, CooldownKey = "SukunaSlot5", ReadyAttribute = "SukunaOpenReady", Kind = "Regalia" },
					{ Id = "MalevolentShrine", Level = 5, Cooldown = 120, ReadyAttribute = "SukunaDomainReady", Kind = "Regalia" },
				},
			},
		},
	},
}

function WeaponCatalog.getStyle(weaponId, sukunaForm)
	if type(weaponId) ~= "string" then
		return nil
	end
	local entry = WeaponCatalog.ById[weaponId]
	if not entry then
		return nil
	end
	if entry.Forms then
		return entry.Forms[tonumber(sukunaForm) or 1] or entry.Forms[1]
	end
	return entry
end

return WeaponCatalog
