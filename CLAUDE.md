# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
# Run all tests
lua tests.lua          # pure logic (Core.lua)
lua tests_events.lua   # events, sync and trades against a stubbed WoW API
lua tests_panel.lua    # loot panel with the real AceGUI, checks for frame leaks

# Run tests with busted (if installed)
busted tests.lua

# Lint
luacheck .
```

No build step — Lua files are loaded directly by the WoW client.

## Architecture

**ObisLootAddon** is a WoW raid loot distribution addon (Lua/Ace3, WoW Interface 120000). It manages roll-based loot with mainspec/offspec/transmog priorities and syncs state across all raid members via AceComm.

### Core Separation

The most important architectural rule: **Core.lua contains only pure logic with no WoW API calls.** This is what makes unit testing possible without a WoW client. Everything else (Events.lua, LootManager.lua, etc.) may call WoW API freely.

### File Roles

- **ObisLoot.lua** — Entry point. AceAddon init, SavedVariables (`ObisLootAddonDB`), minimap button.
- **classes.lua** — JSDoc `@class` type definitions for all shared data structures.
- **Core.lua** — Pure logic: roll sorting, winner determination (`ErmittleGewinner`), armor eligibility, set bonus priority, week start calculation.
- **Events.lua** — WoW event handlers and `/ola` slash commands. Bridges WoW events to LootManager/Core.
- **LootManager.lua** — Loot detection state machine: loot pool, pre-selections, auto-roll execution.
- **Sync.lua** — AceComm (prefix `"ObiLoot"`) serialization/broadcast of winners, pre-rolls, full syncs.
- **GearInspector.lua** — Inspect queue for raid members' gear; estimates who could use an item (class, item level, upgrade track).
- **TokenManager.lua** — Set token detection via tooltip scanning; counts equipped set pieces from the inspected gear.
- **TradeAssistant.lua** — Trade window automation for handing out won items.
- **SettingsGUI.lua** — Settings window (loot master, token handling, auto-pass).
- **DebugMode.lua** — Simulates boss drops and draws for in-game testing.
- **gui.lua / liverolls.lua / LootPopup.lua / MainRosterGUI.lua** — AceGUI UI windows.
- **tests.lua** — 51 unit tests covering Core.lua and player.lua logic. Runs standalone.

### Key Data Flow

Boss drop → `START_LOOT_ROLL` event → `LootManager.HandleLootRoll()` → `LootPopup` shows MS/OS/Tmog/Pass buttons → players pre-select → manager starts roll → `ExecuteAutoRoll()` → roll results parsed from `CHAT_MSG_SYSTEM` → `Core.ErmittleGewinner()` determines winner → `Sync.BroadcastWinners()` distributes to raid.

### Roll Priority (Core.SortRolls + Core.ErmittleGewinner)

1. Roll tier: Mainspec (1–100) > Offspec (1–50) > Transmog (1–10)
2. Main account > Alt account
3. Fewest prior wins (a higher roll loses to someone with fewer wins)
4. Higher roll value (only when win counts are equal)

When `tokenHandling` is enabled, prior win counts are tracked separately for tokens vs. non-token items.

### State

**Persisted** (`ObisLootAddonDB`): `Ids` (raid sessions + item history), `MainRoster` (main/alt flags), `History` (weekly sessions), `isLootMaster`, `tokenHandling`.

**Ephemeral**: `lootPool` (current pre-selection state), `rerollArchive` (last roll result for rerolls), `currentId.roster` (raid member cache). Pending loot is cleared when a different raid is entered or the raid group is left.

### Sync Protocol (AceComm)

Payload types: `WINNERS`, `FULL_SYNC`, `SYNC_REQUEST`, `PRE_ROLL`, `PRE_ROLL_SYNC`, `ROLL_START`, `REROLL_START`, `LOOT_MASTER`. Only managers broadcast winners/full syncs; any player broadcasts their own pre-roll selection.

### Tests

Tests in `tests.lua` use a minimal hand-rolled framework (`assertEqual`, `assertTrue`, etc.) and factory helpers (`makePlayer()`, `makeRoll()`). Tests source Core.lua and player.lua directly via `dofile`. Add new test suites following the existing pattern — group related cases under a `=== SuiteName ===` header with individual `PASS`/`FAIL` output.

---

# EXODIA Code Stewardship Policy

This policy guides AI agents to minimize token waste. Copy it into your CLAUDE.md, .cursorrules, or agents.md file.

## Tool Preferences

When EXODIA MCP servers are available, prefer them over brute-force alternatives:

### Code Reading
- **Prefer** jCodeMunch `search_symbols` / `get_file_outline` to retrieve specific functions, classes, or types.
- **Avoid** reading entire files when you only need one symbol. A 500-line file costs ~3,800 tokens; a single symbol costs ~700.
- Built-in tools (Read, Grep, Glob) are fine for small files or when jCodeMunch doesn't have what you need.

### Code Navigation
- **Prefer** Serena for Go-to-Definition and Find-All-References when tracing how a function is used across the codebase.
- **Avoid** grepping for function names across dozens of files when an LSP query gives precise results.

### Architecture Understanding
- **Prefer** Codebase-Memory to understand module relationships, dependency graphs, and cross-service connections.
- **Avoid** reading 10+ files just to understand how the app is structured.

### Terminal Output
- **Prefer** prefixing verbose commands with `rtk` (e.g., `rtk npm run build`, `rtk pytest -v`).
- **Avoid** dumping raw build/test output into context. A failed build log can waste 10,000+ tokens when RTK compresses it to ~800.
- Use AI-Distiller for outputs that must be seen in full but can be summarized.

### Discovery
- When entering an unfamiliar module, start with `get_file_outline` or `get_file_tree` to understand the structure before reading individual files.

## What NOT to Do

- Don't read entire files to find one function — use jCodeMunch.
- Don't run verbose commands without RTK — compress first.
- Don't guess at architecture — query the knowledge graph.
- Don't ignore these tools and fall back to brute-force reading when the structured tools are available.
