# Roblox Auto System (Studio Module)

Server-authoritative **Auto-Train**, **Auto-Roll**, and **Auto-Rank Up** system with a **Settings GUI** and full reload/cleanup lifecycle for Roblox Studio projects.

## Structure
- `src/ReplicatedStorage/Modules/AutoConfig.luau` — Intervals, Heavy Hit config, Rank progression table, and Roll pool with Pity.
- `src/ServerScriptService/AutoSystem.server.luau` — Server-side toggle handler, loop runner (`task.spawn` / `task.cancel`), Pity roll logic, Rank Up (resets Power only), and player leave cleanup.
- `src/StarterPlayer/StarterPlayerScripts/SettingsAutoUI.client.luau` — Settings panel with animated pill toggle switches, `mountAutoSection` helper, and automatic old-instance kill/cleanup on re-run.
- `default.project.json` — Rojo project mapping for Roblox Studio sync.

## Features
1. **Auto Train** — Periodically awards Power with Heavy Hit multiplier and Rank multiplier.
2. **Auto Roll** — Weighted roll with per-tier Pity tracking.
3. **Auto Rank Up** — Automatically ranks up when Power meets threshold (resets Power only).
4. **Settings GUI** — Clean toggle switches synced with player attributes (`Auto_Train`, `Auto_Roll`, `Auto_RankUp`).
5. **Safe Re-run / Kill Old Instance** — Destroys previous `SettingsGui`, disconnects old `RBXScriptConnection`s, and cancels duplicate server threads via `task.cancel`.
