# UI Overhaul — Unified Boss Loot Panel

## Context

The addon's UI is split across 4 files (gui.lua, liverolls.lua, LootPopup.lua, MainRosterGUI.lua) using plain AceGUI with no custom styling. Players must juggle separate windows for pre-selection, live rolls, and loot history. The loot master workflow requires switching between windows constantly. The visual style is generic AceGUI default — functional but dated.

This overhaul merges the three loot-related windows into a single unified boss panel and applies a clean & minimal visual style across all UI.

## Goals

1. **Unified UX**: One window per boss handles pre-select → rolling → results → trade
2. **Visual polish**: Dark semi-transparent backgrounds, color-coded badges, item quality borders
3. **Better information density**: Resolved items collapse, active items expand with scrollable rolls
4. **Code simplification**: 3 files → 1 new file + 1 shared helpers file

## Non-Goals

- Dropping AceGUI (staying within Ace3 ecosystem)
- Changing Core.lua logic or Sync protocol
- Reworking the data model or SavedVariables structure

## Architecture

### File Changes

| Action | File | Role |
|--------|------|------|
| **CREATE** | `BossLootPanel.lua` | Unified boss panel — all loot phases |
| **CREATE** | `UIHelpers.lua` | Shared styling: backdrop, colors, badge factory |
| **RESTYLE** | `MainRosterGUI.lua` | Same function, new visual style |
| **DELETE** | `gui.lua` | Replaced by BossLootPanel |
| **DELETE** | `liverolls.lua` | Replaced by BossLootPanel (inline rolls) |
| **DELETE** | `LootPopup.lua` | Replaced by BossLootPanel |
| **MODIFY** | `ObisLootAddon.toc` | Update file list |
| **MODIFY** | `Events.lua` | Update UI call sites |
| **MODIFY** | `ObisLoot.lua` | Update ToggleMainFrame, minimap button |
| **MODIFY** | `Sync.lua` | Update UI refresh callbacks |
| **MODIFY** | `LootManager.lua` | Update UI trigger calls |
| **MODIFY** | `DebugMode.lua` | Update `UpdateLootPopup()` and `UpdateRollDisplay()` calls |
| **MODIFY** | `TokenManager.lua` | Update `UpdateLootPopup()` call |

### UIHelpers.lua

Shared constants and factory functions:

- `Colors` table: MS red (#e94560), OS blue (#53a8b6), TMog purple (#e0b0ff), traded green (#2ecc71), rolling yellow (#ffd100)
- `CreateStyledFrame(parent, opts)` — dark backdrop frame with thin border
- `CreateItemIcon(parent, itemLink, size)` — icon with quality-colored border
- `CreateBadge(parent, text, colorKey)` — small colored badge (e.g., "MS 87")
- `CreateActionButton(parent, text, colorKey, onClick)` — styled button
- `CreatePulsingText(parent, text)` — FontString with AnimationGroup for alpha pulse (used for "Rolling..." indicator)
- `CreateAccentBar(frame, color)` — raw Texture anchored to left edge of a frame (boss section accent, not an AceGUI child)
- `BACKDROP_DARK` — reusable backdrop table for SetBackdrop

Note: styling functions operate on raw WoW frames (widget.frame), not AceGUI widget objects. AceGUI widgets expose their underlying frame via the `.frame` property.

### BossLootPanel.lua

Single AceGUI Frame that displays all items for one boss (active) or all bosses (history mode).

**Modes:**
- **Active mode**: Triggered by boss kill / START_LOOT_ROLL. Shows items for current boss with full interaction (pre-select, roll, trade).
- **History mode**: Triggered by minimap click or /ola. Shows raid selector + collapsible boss sections with resolved items.
- **Mode priority**: If a roll is in progress and the player clicks the minimap button, the panel opens in active mode (showing the current boss). History mode is only shown when no loot pool items are pending.

**Item row states:**

1. **Pre-selection**: Item icon + name + subtext + MS/OS/TMog/Pass buttons + summary badges + Roll button (manager). Expandable to show who selected what.
2. **Rolling**: Item icon + name + "Rolling..." indicator + scrollable live rolls area (grouped by tier: MS→OS→TMog, sorted by roll value within tier, Main before Alt). Stop button (manager). Non-active items auto-collapse.
3. **Resolved**: Single collapsed row — item icon + name + winner (class-colored) + roll badge + Trade button or ✓ traded.
4. **Traded**: Same as resolved but Trade button replaced with green ✓.

**Scrollable rolls area:**
- Fixed max-height container with overflow scroll
- Header: "Live Rolls" label + "N rolled · M pending" count
- Tier section headers (Mainspec / Offspec / Transmog)
- Each roll row: class-colored name + Main/Alt tag + roll value badge

**History mode layout:**
- Top bar: raid selector dropdown (All Raids / Current / Past raids by ID)
- Boss sections: collapsed by default showing boss name + item count + resolved count
- Click boss header to expand → shows item rows in resolved/traded state
- Same visual treatment as active mode resolved rows

**Manager controls:**
- Roll button per item (only in pre-selection phase)
- Stop Roll button (only in rolling phase, embedded in expanded roll area)
- Trade button on resolved items (checks IsInTradeRange, updates color)
- Winner dropdown on resolved items (editable, for manual corrections)
- Roll-art dropdown on resolved items (MS/OS/TMog correction, same as current `ChangeRollArt`)

**Rolling constraint:** Only one item can be in rolling state at a time (enforced by `self.currentItem`). The stop button appears on whichever item is currently rolling.

**Reroll behavior:** When a reroll is triggered (`/ola reroll`), the resolved item transitions back to rolling state. The `rerollArchive` stores the previous result.

**Reroll UI — Expandable Previous Roll:**
- New rolls shown normally in the scrollable roll area
- Below the new rolls: a collapsed section "▸ Previous roll (N rolls, reason)" — e.g., "(3 rolls, tied at 94)"
- Click to expand and reveal the full previous roll list (greyed out, read-only)
- Collapse again to hide. Collapsed by default to keep it clean.
- The item header shows "● Reroll" in yellow instead of "● Rolling..." to distinguish from first roll
- Data source: `rerollArchive[itemLink]` contains the previous `itemRoll` with its `rolls[]` and `gewinner[]`

**Non-manager view:**
- Pre-selection buttons (MS/OS/TMog/Pass) for own selections
- Read-only resolved rows (no dropdowns, no trade buttons)
- Summary badges visible

### MainRosterGUI.lua (Restyle)

Keep existing functionality (checkbox list for main/alt designation). Apply new visual style:
- Dark backdrop matching BossLootPanel
- Styled checkboxes with class-colored player names
- Sorted alphabetically, filtered to current raid members

### Integration Points

### Public API

Two methods replace the current `UpdateLootPopup()` and `UpdateRollDisplay()`:

- **`UpdateBossPanel()`** — Full rebuild of panel content. Called when structural changes occur: new items added, item state transitions (pre-select→rolling→resolved), winner determined, pre-selection received. Rebuilds item rows using persistent content wrapper pattern (release scroll content children, not the wrapper itself).
- **`RefreshRollDisplay()`** — Lightweight update of the scrollable rolls area only. Called on every incoming `CHAT_MSG_SYSTEM` roll message. Does NOT rebuild item rows — only adds/re-sorts entries in the active item's scroll frame. This is critical for performance during active rolling.

### Call Site Migration

All call sites across the codebase that currently call `UpdateLootPopup()` or `UpdateRollDisplay()`:

**Events.lua:**
- `CHAT_MSG_SYSTEM` handler → `RefreshRollDisplay()`
- `ToggleLootPopup()` → `ToggleBossPanel()`

**LootManager.lua:**
- `HandleLootRoll()` → `UpdateBossPanel()`
- `SetPreSelection()` → `UpdateBossPanel()`
- `ExecuteAutoRoll()` → `UpdateBossPanel()`
- Roll start → `UpdateBossPanel()`

**Sync.lua:**
- `HandleWinnersSync()` → `UpdateBossPanel()`
- `HandleFullSync()` → `UpdateBossPanel()`
- `HandlePreRollSync()` → `UpdateBossPanel()`

**TokenManager.lua:**
- `INSPECT_READY` callback → `UpdateBossPanel()`

**DebugMode.lua:**
- Simulated drops → `UpdateBossPanel()`
- Simulated rolls → `RefreshRollDisplay()`

**ObisLoot.lua:**
- `ToggleMainFrame()` → opens BossLootPanel (active mode if loot pending, else history mode)
- `ToggleRosterMainFrame()` → unchanged (MainRosterGUI keeps its own toggle)
- Minimap button left-click → `ToggleBossPanel()`
- Minimap button right-click → `ToggleRosterMainFrame()` (unchanged)

### Widget Strategy (AceGUI)

- Main window: `AceGUI:Create("Frame")` with custom SetBackdrop
- Boss sections: clickable `InteractiveLabel` header + `SimpleGroup` content container. Collapse/expand toggles visibility of the content group's raw `.frame` via `:Hide()`/`:Show()`, then calls parent `:DoLayout()`
- Item rows: `SimpleGroup` with inline children (InteractiveLabel for items, custom buttons)
- Scrollable rolls: `ScrollFrame` inside the expanded item row
- Buttons: `Button` widgets with SetBackdrop override for styling
- Dropdowns: `Dropdown` for raid selector and winner editing (manager only)
- Persistent content wrapper pattern (same as current gui.lua) to avoid full tree rebuilds

### Range Ticker Optimization

Current: one C_Timer.NewTicker per untraded item (N tickers).
New: single ticker that iterates visible untraded items and updates their trade button state. Ticker starts when panel shows, stops when hidden.

## Visual Style Reference

- **Background**: `rgba(0,0,0,0.85)` — dark semi-transparent
- **Borders**: `rgba(255,255,255,0.1)` — thin, subtle
- **Boss accent**: 4px wide red vertical bar (#c41e3a)
- **Item quality borders**: match WoW rarity colors on icon frame
- **Roll badges**: MS=#e94560, OS=#53a8b6, TMog=#e0b0ff on dark tinted backgrounds
- **Trade button**: orange (#e67e22) outlined, green (#2ecc71) ✓ when traded
- **Rolling state**: yellow tinted background, pulsing "Rolling..." text
- **Active item**: highlighted border to draw attention
- **Player names**: WoW class colors throughout

### State & Lifecycle

**`self.currentItem` tracking:** Preserved as-is. The panel reads `self.currentItem` to determine which item row to render in rolling state. `RefreshRollDisplay()` uses it to locate the active item's scroll frame for incremental updates.

**Zone change (`ZONE_CHANGED_NEW_AREA`):** If ephemeral state (lootPool) is cleared, the panel auto-switches to history mode or closes if no history exists. The panel checks for valid data before rendering.

**Frame position:** Panel position and size saved via `AceDB` profile (add `panelPosition = {}` to defaults). Restored on creation via `:SetPoint()` / `:SetWidth()` / `:SetHeight()` from saved values. `OnDragStop` and `OnSizeChanged` persist back to DB.

## Verification

1. **Unit tests**: Core.lua tests unchanged (no logic changes)
2. **In-game manual testing**:
   - Boss kill → panel appears with pre-selection buttons
   - Select MS/OS/TMog → badge updates, sync broadcasts
   - Manager clicks Roll → item transitions to rolling state with scrollable rolls
   - Rolls come in → appear in correct tier section, sorted
   - Manager clicks Stop → winner determined, item collapses to resolved
   - Trade button → initiates trade, marks as traded on completion
   - Close and reopen → history mode with collapsible boss panels
   - Raid selector dropdown → shows past raids
   - Roster GUI → restyled popup with class-colored names
3. **Sync verification**: Second client receives updates, panel refreshes correctly
4. **Edge cases**: Empty raid, no items, reroll, manual assignment
