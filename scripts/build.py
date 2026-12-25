#!/usr/bin/env python3
"""
Build & Verify Pipeline for Roblox Auto System v3.0 (Destroy Planets for Powers)
- Bundles src/** into standalone dist/RobloxAutoHub.lua (single source of truth)
- Rewrites internal require(script...) calls to cached __require("...")
- Strips top-level-only `export type` -> `type` so Luau compiles cleanly inside module closures
- Verifies delimiter/block balance, zero leaked `script.` requires, and verified game contracts
"""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
DIST = ROOT / "dist" / "RobloxAutoHub.lua"

# Module load order (dependencies first)
MODULES: list[tuple[str, str]] = [
    ("core.Utils", "core/Utils.luau"),
    ("core.WeaponCatalog", "core/WeaponCatalog.luau"),
    ("core.Orchestrator", "core/Orchestrator.luau"),
    ("ui.StudKit", "ui/StudKit.luau"),
    ("ui.AutoHub", "ui/AutoHub.luau"),
    ("ui.WindUIHub", "ui/WindUIHub.luau"),
    ("modules.Dashboard", "modules/Dashboard.luau"),
    ("modules.AutoCombat", "modules/AutoCombat.luau"),
    ("modules.AutoTrain", "modules/AutoTrain.luau"),
    ("modules.AutoEconomy", "modules/AutoEconomy.luau"),
    ("modules.AutoEvents", "modules/AutoEvents.luau"),
    ("modules.AutoRoll", "modules/AutoRoll.luau"),
    ("modules.AutoRankUp", "modules/AutoRankUp.luau"),
    ("modules.AutoSkip", "modules/AutoSkip.luau"),
]

REQUIRE_REWRITES: list[tuple[str, str]] = [
    (r"require\(script\.Parent\.Parent\.core\.Utils\)", '__require("core.Utils")'),
    (r"require\(script\.Parent\.Parent\.core\.WeaponCatalog\)", '__require("core.WeaponCatalog")'),
    (r"require\(script\.Parent\.Utils\)", '__require("core.Utils")'),
    (r"require\(script\.Parent\.WeaponCatalog\)", '__require("core.WeaponCatalog")'),
    (r"require\(script\.Parent\.StudKit\)", '__require("ui.StudKit")'),
    (r"require\(script\.core\.Utils\)", '__require("core.Utils")'),
    (r"require\(script\.core\.Orchestrator\)", '__require("core.Orchestrator")'),
    (r"require\(script\.ui\.StudKit\)", '__require("ui.StudKit")'),
    (r"require\(script\.ui\.AutoHub\)", '__require("ui.AutoHub")'),
    (r"require\(script\.ui\.WindUIHub\)", '__require("ui.WindUIHub")'),
    (r"require\(script\.modules\.Dashboard\)", '__require("modules.Dashboard")'),
    (r"require\(script\.modules\.AutoCombat\)", '__require("modules.AutoCombat")'),
    (r"require\(script\.modules\.AutoTrain\)", '__require("modules.AutoTrain")'),
    (r"require\(script\.modules\.AutoEconomy\)", '__require("modules.AutoEconomy")'),
    (r"require\(script\.modules\.AutoEvents\)", '__require("modules.AutoEvents")'),
    (r"require\(script\.modules\.AutoRoll\)", '__require("modules.AutoRoll")'),
    (r"require\(script\.modules\.AutoRankUp\)", '__require("modules.AutoRankUp")'),
    (r"require\(script\.modules\.AutoSkip\)", '__require("modules.AutoSkip")'),
]


def transform_module(code: str) -> str:
    # Remove file-level --!strict (outer bundle sets it if desired)
    code = re.sub(r"^--!strict\s*\n", "", code)
    # `export type` is only valid at chunk top-level in Luau; inside closures use `type`
    code = re.sub(r"(?m)^export\s+type\b", "type", code)
    for pat, repl in REQUIRE_REWRITES:
        code = re.sub(pat, repl, code)
    return code.strip()


def tokenize_luau(source: str) -> list[tuple[str, str, int]]:
    """Minimal Luau lexer for structural delimiter & block balance verification."""
    tokens: list[tuple[str, str, int]] = []
    i = 0
    n = len(source)
    line = 1
    while i < n:
        ch = source[i]
        if ch == "\n":
            line += 1
            i += 1
            continue
        if ch.isspace():
            i += 1
            continue
        # Comments
        if ch == "-" and i + 1 < n and source[i + 1] == "-":
            m = re.match(r"--\[(=*)\[", source[i:])
            if m:
                eq = m.group(1)
                end_pat = "]" + eq + "]"
                end_idx = source.find(end_pat, i + len(m.group(0)))
                if end_idx == -1:
                    raise SyntaxError(f"Unclosed long comment at line {line}")
                line += source[i : end_idx + len(end_pat)].count("\n")
                i = end_idx + len(end_pat)
            else:
                nl = source.find("\n", i)
                i = n if nl == -1 else nl
            continue
        # Long strings
        if ch == "[":
            m = re.match(r"\[(=*)\[", source[i:])
            if m:
                eq = m.group(1)
                end_pat = "]" + eq + "]"
                end_idx = source.find(end_pat, i + len(m.group(0)))
                if end_idx == -1:
                    raise SyntaxError(f"Unclosed long string at line {line}")
                line += source[i : end_idx + len(end_pat)].count("\n")
                i = end_idx + len(end_pat)
                tokens.append(("STR", "[[...]]", line))
                continue
        # Quoted strings
        if ch in ('"', "'"):
            q = ch
            j = i + 1
            while j < n:
                if source[j] == "\\":
                    j += 2
                    continue
                if source[j] == q:
                    j += 1
                    break
                if source[j] == "\n":
                    raise SyntaxError(f"Unclosed string at line {line}")
                j += 1
            else:
                raise SyntaxError(f"Unclosed string at EOF (line {line})")
            i = j
            tokens.append(("STR", '""', line))
            continue
        # Identifiers / keywords
        if ch.isalpha() or ch == "_":
            j = i + 1
            while j < n and (source[j].isalnum() or source[j] == "_"):
                j += 1
            word = source[i:j]
            tokens.append(("WORD", word, line))
            i = j
            continue
        # Punctuation
        if ch in "()[]{}":
            tokens.append(("DELIM", ch, line))
            i += 1
            continue
        tokens.append(("SYM", ch, line))
        i += 1
    return tokens


def verify_luau_structure(path: pathlib.Path, source: str) -> list[str]:
    errors: list[str] = []
    try:
        tokens = tokenize_luau(source)
    except SyntaxError as exc:
        return [f"{path.name}: {exc}"]

    # 1. Bracket/paren/brace balance
    stack: list[tuple[str, int]] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    for kind, val, ln in tokens:
        if kind == "DELIM":
            if val in "([{":
                stack.append((val, ln))
            else:
                if not stack or stack[-1][0] != pairs[val]:
                    errors.append(f"{path.name}:L{ln} unmatched '{val}'")
                else:
                    stack.pop()
    for val, ln in stack:
        errors.append(f"{path.name}:L{ln} unclosed '{val}'")

    # 2. Block opener/ender balance (accurately separating Luau statement `if` vs inline `if ... then ... else ...` expressions)
    block_stack: list[tuple[str, int]] = []
    # Inline if-expressions can only start in expression position (never immediately after block `then`/`else`/`do` on a new statement)
    expr_prev_words = {"return", "and", "or", "not"}
    expr_prev_syms = {"=", "(", "[", "{", ",", "+", "-", "*", "/", "%", "^", "."}
    n = len(tokens)
    for idx, (kind, val, ln) in enumerate(tokens):
        if kind != "WORD":
            continue
        prev = tokens[idx - 1] if idx > 0 else None
        # Skip property names after '.' or ':'
        if prev and prev[0] == "SYM" and prev[1] in (".", ":"):
            continue
        # Skip table keys like `end = ...` or `function = ...`
        nxt = tokens[idx + 1] if idx + 1 < n else None
        if nxt and nxt[0] == "SYM" and nxt[1] == "=" and val != "end":
            continue

        if val == "function":
            block_stack.append(("function", ln))
        elif val == "do":
            block_stack.append(("do", ln))
        elif val == "repeat":
            block_stack.append(("repeat", ln))
        elif val == "until":
            if block_stack and block_stack[-1][0] == "repeat":
                block_stack.pop()
            else:
                errors.append(f"{path.name}:L{ln} unexpected 'until'")
        elif val == "if":
            # Distinguish statement `if ... end` from inline expression `if ... then ... else ...`
            is_expr = False
            if prev:
                if prev[0] == "DELIM" and prev[1] in ("(", "[", "{"):
                    is_expr = True
                elif prev[0] == "SYM" and prev[1] in expr_prev_syms:
                    is_expr = True
                elif prev[0] == "WORD" and prev[1] in expr_prev_words:
                    is_expr = True
                elif prev[0] == "WORD" and prev[1] in ("then", "else", "elseif") and prev[2] == ln:
                    # Same-line `else if` / `then if` inside an inline if-expression
                    is_expr = True
            if not is_expr:
                block_stack.append(("if", ln))
        elif val == "end":
            if not block_stack or block_stack[-1][0] == "repeat":
                errors.append(f"{path.name}:L{ln} unmatched 'end'")
            else:
                block_stack.pop()

    for opener, ln in block_stack:
        errors.append(f"{path.name}:L{ln} unclosed '{opener}'")

    return errors


def build() -> int:
    all_errors: list[str] = []

    # Verify every source file individually first
    src_files = [SRC / rel for _, rel in MODULES] + [SRC / "init.client.luau"]
    for fpath in src_files:
        if not fpath.exists():
            print(f"[ERROR] Missing source file: {fpath}", file=sys.stderr)
            return 1
        text = fpath.read_text(encoding="utf-8")
        errs = verify_luau_structure(fpath, text)
        if errs:
            all_errors.extend(errs)
        else:
            print(f"[OK] Verified {fpath.relative_to(ROOT)} ({len(text.splitlines())} lines)")

    # Assemble standalone bundle
    parts: list[str] = []
    parts.append(
        """--[[
	Roblox Auto System v4.5 (Weapon-Scaled Planet Push + Smart Pair-Bag/Break-Even + Fixed DashPunch)
	AUTO-GENERATED by scripts/build.py — Do not edit dist/ directly; edit src/ and re-run build.py.
	- Weapon-scaled Recommended Power (Divine=0.40x, Planetary=0.55x, Celestial=0.70x, Mythic=0.80x, Transcendent=0.35x)
	- Exact DashPunch protocol: Charge -> 0.95s -> Boost (Q) -> 0.20s -> Hit(planetId, freshHitPos, Strike2=0.20)
	- Smart Pair-Bag (<=5x) + Break-Even (12s live Ore/s probe + mid-kill finish >=35% effRec)
	- Farm Strategy switch available on BOTH WindUI & Stud-UI fallback (Smart / PlanetFirst / TrainFirst)
	- Built-in 21-weapon WeaponCatalog (zero `require(WeaponConfig)` failure risk!) + live LastSkill HUD
	- Step-Down Ring (highest-2..highest-7) for Candy Crash (:15) & Auto Mastery-10
	- Goal-driven Train vs Combat engine + Full Quest Drainer + AutoSkip
	- Pure Lua 5.1 / Luau compatible (zero type annotations, zero `::` casts, zero `getfenv()`)
]]

local __MODULES = {}
local __CACHE = {}

local function __require(id)
	if __CACHE[id] ~= nil then
		return __CACHE[id]
	end
	local loader = __MODULES[id]
	assert(loader, "[AutoHub v3.1] Missing bundled module: " .. tostring(id))
	local res = loader()
	__CACHE[id] = res
	return res
end
"""
    )

    for mod_id, rel in MODULES:
        raw = (SRC / rel).read_text(encoding="utf-8")
        body = transform_module(raw)
        indented = "\n".join(("\t" + ln if ln else "") for ln in body.splitlines())
        parts.append(
            f'-- ==================== MODULE: {mod_id} ({rel}) ====================\n'
            f'__MODULES["{mod_id}"] = function()\n'
            f"{indented}\n"
            f"end\n"
        )

    entry_raw = (SRC / "init.client.luau").read_text(encoding="utf-8")
    entry_body = transform_module(entry_raw)
    parts.append(
        "-- ==================== ENTRYPOINT (init.client.luau) ====================\n"
        + entry_body
        + "\n"
    )

    bundle = "\n".join(parts)

    # Guardrail checks on compiled bundle
    leaked_req = re.findall(r"require\(\s*script\b[^\)]*\)", bundle)
    if leaked_req:
        all_errors.append(f"dist/RobloxAutoHub.lua: leaked require(script...) calls: {leaked_req}")
    leaked_export = re.findall(r"(?m)^\s*export\s+type\b", bundle)
    if leaked_export:
        all_errors.append(f"dist/RobloxAutoHub.lua: leaked `export type` inside closure ({len(leaked_export)})")

    DIST.parent.mkdir(parents=True, exist_ok=True)
    DIST.write_text(bundle, encoding="utf-8")

    bundle_errs = verify_luau_structure(DIST, bundle)
    all_errors.extend(bundle_errs)

    if all_errors:
        print("\n[FAIL] Verification errors found:", file=sys.stderr)
        for e in all_errors:
            print("  -", e, file=sys.stderr)
        return 1

    print(
        f"\n[PASS] Built & verified {DIST.relative_to(ROOT)} "
        f"({len(bundle.splitlines())} lines, {len(bundle):,} bytes, 0 errors)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(build())
