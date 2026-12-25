# Roblox Auto System (Destroy Planets for Powers)

![Status](https://img.shields.io/badge/Status-Active-brightgreen) ![Language](https://img.shields.io/badge/Luau-Roblox-blue)

Modular Roblox client automation hub + standalone single-file bundle (`dist/RobloxAutoHub.lua`) for **Destroy Planets for Powers**, uniting **Auto Train**, **Auto Roll Collect**, and **Auto Rank Up** under a clean tabbed UI (`F6` / top-right `⚡ Auto Hub` pill) with synchronous kill-old-instance cleanup on re-run.

---

## Core Features

1. **Modular `AutoTrain` (`src/modules/AutoTrain.luau`)**
   - Locates your own ship's `PunchBag` (`CollectionService:GetTagged("PunchBag")`), walks to `TrainConfig.StandCFrame`, and triggers `Remotes.TrainStart` cleanly so the game's native `TrainClient` handles legal `RepTime` punches with zero remote spam.
   - Auto-claims `Remotes.TrainBoostOffer` via `Remotes.TrainBoostClaim`.
   - Optional **Auto Buy / Equip Best Bag** via `Remotes.BuyBar` & `Remotes.EquipBag` using `Stats.Ore` and `OwnedBags`.
2. **Modular `AutoRoll` (`src/modules/AutoRoll.luau`)**
   - Monitors Core Reactor `RollState` (`Rolling` / `Held`), walks to your ship's `CollectPrompt` when ready, collects the weapon, and resumes training automatically.
   - Displays live Reactor Level, last roll result, and per-tier Pity counters (`RollCount_*`).
   - Optional **Auto Trait Reroll** (`OFF` by default) via `Remotes.TraitAction:InvokeServer("Roll")`.
3. **Modular `AutoRankUp` (`src/modules/AutoRankUp.luau`)**
   - Tracks `LocalPlayer.Stats.Power` against `RebirthConfig.Next(RebirthConfig.Of(LocalPlayer))` with a live progress bar and multiplier preview.
   - Automatically invokes `Remotes.RebirthAction:InvokeServer("Rebirth")` when ready, plus a 1-click **Rank Up Now** button.
4. **Synchronous Kill-Old-Instance Lifecycle**
   - Registers `_G.__ROBLOX_AUTO_SYSTEM_STOP__` (and `getgenv` if available) so re-running synchronously destroys the old GUI, disconnects all `RBXScriptConnection`s, cancels all loops, and halts movement before starting fresh.

---

## Project Structure

```text
roblox-auto-system/
├── src/
│   ├── init.client.luau          # Entrypoint wiring AutoHub + modules
│   ├── ui/
│   │   └── AutoHub.luau          # Tabbed Hub UI + top-right pill + F6 hotkey
│   └── modules/
│       ├── AutoTrain.luau        # PunchBag training, boost claim & bag upgrade
│       ├── AutoRoll.luau         # Core Reactor collect, Pity & optional trait roll
│       └── AutoRankUp.luau       # RebirthConfig Power check & Auto Rank Up
├── dist/
│   └── RobloxAutoHub.lua         # Standalone single-file bundle (ready to run)
├── .gitignore
└── README.md
```

---

## Quick Run (Standalone Bundle)

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/MatTew-png/roblox-auto-system/main/dist/RobloxAutoHub.lua?t=" .. tostring(os.time())))()
```

Press **`F6`** or click the top-right **`⚡ Auto Hub`** button to open/close the panel.
