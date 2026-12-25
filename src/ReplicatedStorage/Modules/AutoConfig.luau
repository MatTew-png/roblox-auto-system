--!strict
local AutoConfig = {}

AutoConfig.Intervals = {
	Train = 0.25,  -- ตีกระสอบทุก 0.25 วิ
	Roll = 3.0,    -- สุ่มอาวุธทุก 3 วิ
	RankUp = 1.0,  -- เช็ก Rank Up ทุก 1 วิ
}

AutoConfig.HeavyHitEvery = 10
AutoConfig.HeavyHitMult = 5

-- ตัวอย่างตาราง Rank (ปรับเพิ่มได้ตามเกมของคุณ)
AutoConfig.Ranks = {
	{ PowerRequired = 5_000, Mult = 1.3 },
	{ PowerRequired = 25_000, Mult = 1.3 },
	{ PowerRequired = 150_000, Mult = 1.5 },
	{ PowerRequired = 1_000_000, Mult = 1.5 },
}

-- ตัวอย่างตู้สุ่มพร้อม Pity
AutoConfig.RollPool = {
	{ Id = "Rare", Weight = 700, PityAt = 30 },
	{ Id = "Epic", Weight = 250, PityAt = 60 },
	{ Id = "Legendary", Weight = 45, PityAt = 150 },
	{ Id = "Mythic", Weight = 5, PityAt = 500 },
}

return AutoConfig
