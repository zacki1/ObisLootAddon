# Loot UX Improvements Design

**Date:** 2026-03-28
**Status:** Approved

## Summary

Five interconnected improvements to loot display and winner management:

1. Sort items in drop order in both loot views
2. Show boss headings between items from different encounters
3. Add rollArt dropdown to main view for changing winner roll type
4. Don't remove items on error during winner determination
5. Allow setting a winner manually without rolls

## Data Model Changes

### New fields on `currentId`

- **`dropOrder`** `string[]` — ordered array of itemLink strings, in the order items were detected via `START_LOOT_ROLL`, `/ola post`, or recording mode. Duplicate itemLinks are not re-appended (they merge via `count`). Persisted alongside `items` in `ObisLootCharDB.Ids` and `ObisLootCharDB.History`.

### New field on `itemRoll`

- **`bossName`** `string?` — name of the boss that dropped this item. Set from the last `ENCOUNTER_END` event when the item is first inserted. `nil` when no encounter was detected. For `/ola post` items, `lastBossName` is cleared before insertion so they don't inherit a stale boss name.

### Unchanged

- `currentId.items` remains a dict `{[itemLink]: itemRoll}`. Roll logic (`ErmittleGewinner`, `SortRolls`) is untouched.
- Display order comes from iterating `dropOrder`; roll logic continues to use the dict directly.

### DB reference

All `Ids`, `History`, `isLootMaster`, `tokenHandling` live in **`ObisLootCharDB`** (per-character). `MainRoster` lives in **`ObisLootAddonDB`** (account-wide). All code in this spec uses `ObisLootCharDB` for item data.

### classes.lua updates

```lua
---@class itemRoll
---@field count integer
---@field rolls roll[]
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field isToken boolean
---@field bossName string?          -- NEW: encounter name from ENCOUNTER_END

---@class id
---@field id integer
---@field raidId string?
---@field items itemDict
---@field rerollArchive itemDict
---@field roster roster
---@field dropOrder string[]?       -- NEW: itemLinks in detection order
```

## Feature 1: Drop Order Display

### Tracking

Append to `currentId.dropOrder` when a **new** item is added to `currentId.items` (i.e., the itemLink was not already present). The three insertion points are:

1. **`Events.lua:START_LOOT_ROLL`** — primary detection path
2. **`Events.lua:CHAT_MSG_RAID`** — recording mode
3. **`Events.lua:/ola post`** — manual posting

`LootManager.StartLootRoll` does NOT append to `dropOrder` — it only creates the `currentId.items` entry if `START_LOOT_ROLL` didn't already (a defensive check). If it does create a new entry, it should also append to `dropOrder`.

Initialize `dropOrder = {}` alongside `items = {}` in all places that create a new `currentId` (ObisLoot.lua, Events.lua:CheckAndUpdateWeeklyId, Events.lua:`/ola reset`, DebugMode).

### Display

Both views iterate `dropOrder` to render items in order:

- **LootPopup** (`UpdateLootPopup`): replace `for itemLink, poolEntry in pairs(self.lootPool)` with iteration over `dropOrder`, looking up each item in `lootPool` (skip if not in pool).
- **Main window** (`AddItemsToScroll`, `CreateAllRaidsList`): replace `for itemLink, data in pairs(id.items)` with iteration over `id.dropOrder`, looking up each item in `id.items`.

Fallback: if `dropOrder` is nil or empty (legacy data), fall back to `pairs(items)`.

Items kept after error (Feature 4) remain in `dropOrder` since they were appended at creation time.

### Sync

Include `dropOrder` in `FULL_SYNC` payload. `HandleFullSync` must store the received `dropOrder` on `currentId`.

`HandleWinnersSync` can create new item entries for items the client hasn't seen yet — if it does, append the itemLink to `currentId.dropOrder` so it appears in display.

## Feature 2: Boss Encounter Headings

### Detection

Register `ENCOUNTER_END` event in `Events.lua`. On fire, store the boss name:

```lua
function ObisLootAddon:ENCOUNTER_END(_, encounterID, encounterName, difficultyID, groupSize, success)
    if success == 1 then
        self.lastBossName = encounterName
    end
end
```

`self.lastBossName` is ephemeral — resets on `ZONE_CHANGED_NEW_AREA` (same as other ephemeral state).

### Tagging

When inserting a new item into `currentId.items`, set `itemRoll.bossName = self.lastBossName`.

Every client independently tags `bossName` from their own `ENCOUNTER_END` event. On `FULL_SYNC`, the manager's values win (full overwrite).

For `/ola post`: clear `self.lastBossName` before item insertion so manually posted items don't inherit a stale boss name.

### Display

When iterating `dropOrder` for display, track the previous item's `bossName`. When it changes (including from `nil` to a value), insert a heading widget:

```
=== Kael'thas Sunstrider ===
[item1] [winner] [rollArt]
[item2] [winner] [rollArt]
=== Lady Vashj ===
[item3] [winner] [rollArt]
```

Items with `nil` bossName get no heading. When transitioning from a non-nil bossName back to `nil` (e.g., boss items followed by `/ola post` items), insert a blank separator heading (no text) to visually separate them from the previous boss group.

### Sync

`bossName` is part of `itemRoll` and travels with `FULL_SYNC` and `WINNERS` payloads automatically (it's inside the items dict).

## Feature 3: RollArt Dropdown on Main View

### Location

In `gui.lua:CreateItemListItem`, add a new `Dropdown` widget after the winner dropdown, labeled "Typ:".

### Layout

Adjust relative widths to fit the new dropdown:

| Widget | Current | New |
|--------|---------|-----|
| Item label | 0.33 | 0.24 |
| Winner dropdown | (remaining) | 0.24 |
| RollArt dropdown | — | 0.14 |
| "Rolls ausgeben" button | (remaining) | 0.14 |
| Trade controls | 0.33 | 0.20 |

Note: widths sum to 0.96 to avoid AceGUI Flow layout rounding issues that push widgets to a new row.

### Content

Three entries: `{ "mainspec", "offspec", "transmog" }` with display labels `{ "MS", "OS", "TMog" }`.

### Behavior

- Shows the current winner's `gewinner.rollArt` as selected value.
- On change (`OnValueChanged`): update `gewinner.rollArt` in the data, call `SaveId()` and `BroadcastWinners(item)`.
- Disabled for non-managers (same pattern as winner dropdown).

### Callback

```lua
local function ChangeRollArt(widget, event, index)
    local item = widget:GetUserData("item")
    local gewinner = widget:GetUserData("winner")
    local rollArts = { "mainspec", "offspec", "transmog" }
    for _, winner in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
        if winner.player.guid == gewinner.player.guid then
            winner.rollArt = rollArts[index]
        end
    end
    ObisLootAddon:SaveId()
    ObisLootAddon:BroadcastWinners(item)
end
```

## Feature 4: Don't Remove Items on Error

### Current behavior

In `Events.lua:ErgebnisseAusgeben`, when `#gewinner < itemData.count`:

```lua
SendChatMessage("Fehler beim ermitteln der Gewinner", "RAID")
if self.currentItem then
    self.currentId.items[self.currentItem] = nil  -- DELETES the item
end
```

### New behavior

Remove the `self.currentId.items[self.currentItem] = nil` line entirely. The item remains with `gewinner = {}` (or whatever partial state ErmittleGewinner returned) and `rolls` intact. The UI already renders items with empty `gewinner` as unresolved (via `CreateUnresolvedItem`). The item stays in `dropOrder` since it was appended at creation.

The manager can then reroll (`/ola reroll`) or manually assign a winner (Feature 5).

### Reroll preserves bossName

When `/ola reroll` resets an item's data (`{ count, gewinner = {}, rolls = {} }`), it must preserve all existing fields except `gewinner` and `rolls` — specifically `bossName` (for boss headings) and `isToken` (for token-aware winner determination in `ErgebnisseAusgeben`).

## Feature 5: Manual Winner Assignment (Without Rolls)

### Scope

Manual assignment is only available for **`currentId`** items (current raid). Historical items from past raids are view-only — no manual assignment, no broadcast.

To distinguish current vs. historical: pass a boolean `isCurrent` parameter through `AddItemsToScroll` to `CreateUnresolvedItem`. Set `isCurrent = true` when rendering `self.currentId`, `false` for historical `History` entries. The player/rollArt dropdowns and Roll starten button only appear when `isCurrent and isManager`.

This also applies to Feature 3: `ChangeWinner` and `ChangeRollArt` both access `ObisLootCharDB.Ids[0]` which is `currentId`. The winner and rollArt dropdowns are only interactive for current raid items.

### Trigger

When a manager selects a player name from the player dropdown on an **unresolved** item (one with `#gewinner == 0` or `#gewinner < count`), this is a manual assignment.

### Implementation

In `CreateUnresolvedItem`, add a player dropdown and a rollArt dropdown (manager only, current raid only):

1. Player dropdown: uses `GetMemberNamesOfCurrentId()` (current raid roster).
2. RollArt dropdown: same three entries as Feature 3 (`MS`, `OS`, `TMog`), defaults to `mainspec`.
3. On selecting a player: create a new roll entry `{ player = selectedPlayer, roll = 0, rollArt = <rollArt dropdown value> }`.
4. Check that `selectedPlayer.guid` is not already in `gewinner` (prevent duplicate assignments for same player).
5. Insert into `itemData.gewinner`, call `SaveId()` and `BroadcastWinners(item)`.
6. Refresh the main frame to show the item as resolved (or partially resolved if `count > 1`).

The `roll = 0` signals manual assignment. Display code already handles any roll value.

For items with `count > 1`, the manager can assign multiple winners by selecting from the dropdown repeatedly — each selection adds another entry to `gewinner` until `#gewinner == count`. Duplicate player GUIDs are rejected.

### UI for unresolved items (manager view)

Current: `[item label] [Roll starten button]`
New: `[item label] [player dropdown] [rollArt dropdown] [Roll starten button]`

The player dropdown and rollArt dropdown allow manual assignment. The Roll starten button allows the normal roll flow. Both options coexist.

## Sync Impact

| Payload | Changes |
|---------|---------|
| `WINNERS` | No structural change. `gewinner` entries with `roll = 0` sync like any other. `bossName` is inside `itemRoll` and syncs automatically. |
| `FULL_SYNC` | Add `dropOrder` array to payload. `HandleFullSync` stores received `dropOrder` on `currentId`. `bossName` inside items syncs automatically. |
| `SYNC_REQUEST` | No change. |
| `PRE_ROLL` / `PRE_ROLL_SYNC` / `ROLL_START` / `LOOT_MASTER` | No change. |

When `HandleWinnersSync` creates a new item entry, it appends to `currentId.dropOrder`.

## Testing

### Pure logic (Core.lua, testable in tests.lua)

- No new Core.lua functions needed for these features — changes are in Events/GUI layer.

### Manual testing checklist

- [ ] Kill boss -> items appear in drop order in both LootPopup and main window
- [ ] Kill second boss -> heading separates first boss's items from second boss's items
- [ ] `/ola post` items have no boss heading (lastBossName cleared)
- [ ] Resize main window -> rollArt dropdown renders correctly
- [ ] Change rollArt on a winner -> broadcasts to raid, other clients see update
- [ ] Roll error (fewer winners than items) -> item stays in UI as unresolved
- [ ] Manually assign winner on unresolved item -> creates gewinner entry, broadcasts
- [ ] Manually assign same player twice -> rejected (no duplicate GUIDs)
- [ ] Full sync to new client -> drop order, boss names, and manual winners preserved
- [ ] Legacy data (no dropOrder) -> falls back to pairs() iteration gracefully
- [ ] Historical raids display items in order (dropOrder persisted in History)
- [ ] Manual assignment only available for current raid items, not historical
