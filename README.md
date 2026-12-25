# ⚡ Roblox Auto System v3.0 — Destroy Planets for Powers (Full-Loop Hub)

Modular Luau automation suite and standalone single-file bundle (`dist/RobloxAutoHub.lua`) built strictly against verified `ReplicatedStorage.Shared.*` and `ReplicatedStorage.Remotes.*` game contracts for **Destroy Planets for Powers**.

---

## 🚀 Quick Run (Permanent Single-Line Loadstring)

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/MatTew-png/roblox-auto-system/main/dist/RobloxAutoHub.lua?t=" .. os.time()))()
```

- **Toggle UI:** Press **`F6`**, click the floating **`⚡ Auto Hub v3`** pill (top-right, left of Settings gear), or click **`⚡ Auto Hub v3`** directly inside the game's Settings header.
- **Safe Hot-Reload:** Re-executing the script synchronously tears down all threads, connections, locks, and UI from the previous instance before mounting cleanly.

---

## ✨ What's Inside v3.0 (End-to-End Full Loop)

| Tab | Module | Verified Capabilities |
| :--- | :--- | :--- |
| **🏠 Home** | `Dashboard` + `Orchestrator` | **🤖 Full Autopilot** master switch, **Stage Presets** (`🌱 Early G1–2`, `🚀 Mid G3–7`, `👑 Endgame G8+`), live telemetry (Planet/Cleared/Rank/Reactor/Ship/Currency/Active Lock), **Anti-AFK**, **Dynamic Stone Swap** (`Heavy`/`Magnet`/`Lucky`), **Save/Load JSON Config**, **🎁 1-Click Redeem All Codes**. |
| **⚔️ Combat** | `AutoCombat` | Legal-cadence `Punch`, equipped weapon `WeaponUse` skills, Fist `Haki` (×2.5) + `Storm`, `DashPunch`, Ship Lv 3+ `CannonFire` & Lv 5 `TurretFire`, `ShipTravel` (`Push` next un-obliterated planet to rush Reactor Lv 9 / `Farm` highest unlocked / `Stay`), optional Auto Equip Best Weapon, and smart **Combat ↔ Train** duty cycling. |
| **🥊 Train** | `AutoTrain` | Walks to your own ship's `PunchBag` and triggers `TrainStart` (lets native `TrainClient` run legal `RepTime` punches), auto-claims `TrainBoostOffer` → `TrainBoostClaim`, auto buys/equips best `PunchBag` (`BuyBar`/`EquipBag`). |
| **💰 Econ** | `AutoEconomy` | Zero-waste background claims (`QuestAction`, `AchievementClaim`, `RewardAction` Daily/Playtime/Group/Codes), **Smart Auto Upgrade Tree** (`UpgradeAction`) following the exact Shard ROI roadmap (`Finder +40% → Attack/Crit/Echo/CD → Cannon/Shells Lv3+ → Base Weapons → Mastery → Endgame`), and **Auto Ship Upgrade** Lv 1→5 (`ShipUpgrade`). |
| **⏱️ Events** | `AutoEvents` | Live **Raid (`:00`)** & **Candy Crash (`:15`)** countdown ticker in the Hub header, **Auto Raid** (warps to `Raid`, prioritizes Shield Drones ≥ 3 hits for guaranteed loot, equips `Lucky` Stone before opening `RaidChest`, warps back after), **Auto Candy Crash** rapid planet loop. |
| **🎲 Roll** | `AutoRoll` | Watches `RollState == "Held"`, pauses lower-priority loops cleanly via Orchestrator, walks to `CollectPrompt`, collects & resumes. Includes **🎯 Smart Trait Sniper** (`TraitAction`) with **Auto-Stop** on Band 4 (`Void Heart`, `Ruin`, `Brawler`, `Kingslayer`, `Juggernaut`) or Band 3+. |
| **⬆️ Rank** | `AutoRankUp` | Tracks `Stats.Power` vs `RebirthConfig.Next(rank)`, live progress bar & multiplier preview, invokes `RebirthAction("Rebirth")` immediately on threshold. |

---

## 🧠 Orchestrator Priority Hierarchy

Modules never fight over movement or character state:

```
Raid Boss (:00) [P100] > Candy Crash (:15) [P80] > Core Reactor Collect [P60] > Auto Combat [P40] > Auto Train [P20]
```

Non-blocking services (`AutoRankUp`, `AutoEconomy`, `TraitSniper`, `Anti-AFK`, `DynamicStoneSwap`) run safely alongside any movement task.

---

## 🔧 Build & Verify (Single Source of Truth)

Edit modules under `src/`, then compile and verify `dist/RobloxAutoHub.lua` in one command:

```bash
python scripts/build.py
```

The script bundles all modules in dependency order, rewrites internal `require(...)` calls, normalizes Luau closures, and verifies delimiter & block balance across all 11 source files and the compiled bundle.
