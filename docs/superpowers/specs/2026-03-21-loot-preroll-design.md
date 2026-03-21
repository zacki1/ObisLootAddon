# Loot Pre-Roll & Auto-Pass System — Design Spec

## Goal

Automate boss loot collection and let raid members pre-select their roll preference (main/off/transmog/pass) before the actual roll. Pre-selections are synced between all addon users and auto-executed when the loot master starts rolling.

## Context

The addon already tracks loot winners, rolls, and trade status. It has AceComm-based sync (`Sync.lua`) for broadcasting winner data. This feature adds upstream automation: detecting loot, classifying items, auto-passing, pre-selecting rolls, and auto-executing rolls.

---

## Item Classification

Items are classified using data from `GetLootRollItemInfo(rollID)`:

- **Equipment/Token**: BoP (`bindOnPickup == true`, 5th return value of `GetLootRollItemInfo`) AND Epic+ quality (`quality >= 4`). This catches gear and tier set tokens. These items are auto-passed by non-loot-masters and collected by the loot master.
- **Cosmetic/Other**: Everything else (mounts, pets, hearthstones, BoE items where `bindOnPickup == false`). Normal WoW roll UI — addon does not interfere.

Note: "Loot master" in this spec refers to the player managing loot distribution via this addon — NOT the removed WoW `MASTER_LOOTER` loot mode.

## Auto-Action on START_LOOT_ROLL

When `START_LOOT_ROLL` fires for an equipment/token item:

| Player role | Action | API call |
|-------------|--------|----------|
| Loot master (opt-in setting) | Auto-roll transmog (lowest priority) | Try `RollOnLoot(rollID, LOOT_ROLL_TYPE_DISENCHANT)` if `canDisenchant` is true (8th return of `GetLootRollItemInfo`); fall back to `RollOnLoot(rollID, LOOT_ROLL_TYPE_GREED)` otherwise |
| Everyone else | Auto-pass | `RollOnLoot(rollID, LOOT_ROLL_TYPE_PASS)` |
| Cosmetic items | No action | — (player uses normal WoW roll UI) |

Auto-pass only fires when `ObisLootAddonDB.isLootMaster` is `false`. If nobody in the raid has toggled loot master, no auto-actions occur — players roll normally via WoW UI.

The "I am loot master" setting is a per-character toggle stored in `ObisLootAddonDB.isLootMaster` (default `false`). Toggled via `/ola lootmaster` command. This command is manager-only (raid leader and assists) — the existing permission check in `Events.lua` already covers this.

## Pre-Selection System

### State

Per boss pull, stored in memory only (not persisted to SavedVariables):

```lua
ObisLootAddon.lootPool = {
    [itemLink] = {
        rollIDs = { 12345, 12346 },  -- WoW roll IDs (one per copy if duplicates drop)
        count = 1,                    -- number of copies (incremented on duplicate)
        preSelections = {
            [playerGuid] = "mainspec" | "offspec" | "transmog" | "pass"
        }
    }
}
```

- **Duplicate handling**: If the same item drops twice, `START_LOOT_ROLL` fires twice with different `rollID`s. Both are stored in `rollIDs`, and `count` is incremented. Pre-selections are shared across copies (same item = same roll preference).
- **Cleared** when new boss loot is detected (fresh per boss pull). Detection: a `START_LOOT_ROLL` for an item NOT already in `lootPool` and more than 10 seconds since the last `START_LOOT_ROLL` indicates a new boss pull, which clears the pool.
- **Not persisted** — ephemeral state only needed during loot distribution

### Data Flow: `lootPool` vs `currentId.items`

`lootPool` and `currentId.items` serve different phases:
- **`lootPool`**: Pre-roll phase. Tracks detected loot and pre-selections. Populated by `START_LOOT_ROLL`. Lives in memory only.
- **`currentId.items`**: Roll/winner phase. Tracks actual rolls and winners. Populated by `/ola post` (or "Roll starten" button). Persisted to SavedVariables.

When a roll starts for an item, it moves from `lootPool` (pre-selection) into `currentId.items` (roll tracking). The existing `START_LOOT_ROLL` handler in `Events.lua` continues to populate `currentId.items` as before — `LootManager` additionally populates `lootPool`.

### Selection Flow

1. Boss dies → `START_LOOT_ROLL` fires for each item
2. Equipment/token items get added to `lootPool` and shown in popup
3. Player clicks MS/OS/TMog/Pass button for each item
4. Selection is broadcast to all raid members via `PRE_ROLL` sync message
5. Popup updates with everyone's selections in real-time

### Selection Lifecycle

- Players can change their selection any time before the actual roll
- Changed selections are re-broadcast and update on all clients
- When loot master clicks "Roll starten" for an item, pre-selections are locked and auto-rolled

## Auto-Roll Execution

When the loot master starts a roll for an item (via popup button or `/ola post <item>`):

1. Loot master broadcasts a `ROLL_START` sync message with the `itemLink`
2. Item is posted in raid chat as before (`SendChatMessage`)
3. **On each client** (triggered by receiving `ROLL_START`): if the local player has a pre-selection for this item, auto-roll:
   - `"mainspec"` → `RandomRoll(1, 100)`
   - `"offspec"` → `RandomRoll(1, 50)`
   - `"transmog"` → `RandomRoll(1, 10)`
   - `"pass"` → no action
4. Players without the addon can still `/roll` manually
5. Loot master does `/ola stop` to end the roll and determine winners (existing flow)
6. Item is removed from the popup

**Important**: Only the local player's own pre-selection triggers `RandomRoll`. Each client auto-rolls for itself upon receiving the `ROLL_START` message — the loot master does NOT roll on behalf of others.

**On the loot master's client**: The loot master also auto-rolls for their own pre-selection (if any) immediately, without waiting for the sync message.

## Popup UI (`LootPopup.lua`)

### Trigger

Auto-appears when equipment/token loot is detected from a boss. Can be manually closed and reopened.

### Layout — Collapsed Item Row

```
[Icon] [Item Link]  [MS] [OS] [TMog] [Pass]  |  3 MS, 1 OS  [▼]
```

- **Item icon + link**: with tooltip on hover
- **4 toggle buttons**: MS / OS / TMog / Pass — highlight the active selection
- **Count summary**: compact overview of all pre-selections (e.g. "3 MS, 1 OS, 2 TMog")
- **Expand arrow**: toggles expanded view

### Layout — Expanded Item Row

```
[Icon] [Item Link]  [MS] [OS] [TMog] [Pass]  |  [Roll starten]  [▲]
  Mainspec:  Tankadin, Healer
  Offspec:   Rogue
  Transmog:  Mage
  Pass:      Hunter, Warlock
```

- **Full pre-selection list**: class-colored player names grouped by selection type
- **"Roll starten" button**: loot master only — starts the roll for this item (equivalent to `/ola post <item>`)

### Lifecycle

- Items are removed from popup when their roll is completed (`/ola stop`)
- Popup auto-closes when all items have been rolled
- Popup can be reopened via `/ola loot` command

## Sync Protocol

### New Message Type: `PRE_ROLL`

Sent by any player when they change their pre-selection:

```lua
{
    type = "PRE_ROLL",
    raidId = "...",
    itemLink = "...",
    playerGuid = "Player-0000-...",
    playerName = "Tankadin",
    selection = "mainspec" | "offspec" | "transmog" | "pass"
}
```

### New Message Type: `ROLL_START`

Sent by the loot master when starting a roll for an item (manager-only):

```lua
{
    type = "ROLL_START",
    raidId = "...",
    itemLink = "..."
}
```

On receive: each client checks `lootPool[itemLink].preSelections[myGuid]` and auto-rolls accordingly via `RandomRoll(1, max)`.

### New Message Type: `PRE_ROLL_SYNC`

Full lootPool state for new joiners (response to `SYNC_REQUEST`):

```lua
{
    type = "PRE_ROLL_SYNC",
    raidId = "...",
    lootPool = { [itemLink] = { preSelections = { [guid] = selection } } }
}
```

### Integration with existing sync

- `PRE_ROLL` is sent by everyone (not manager-only) — every player broadcasts their own selection. On receive, validate that `payload.playerGuid` matches the sender's actual identity (cross-reference `sender` name with roster GUIDs) to prevent spoofing.
- `ROLL_START` is sent by managers only — triggers auto-roll execution on all clients
- `PRE_ROLL_SYNC` is sent by raid leader only (same pattern as `FULL_SYNC`)
- Existing `SYNC_REQUEST` handler extended to also respond with `PRE_ROLL_SYNC`

## Settings

| Setting | Storage | Default | Toggle |
|---------|---------|---------|--------|
| I am loot master | `ObisLootAddonDB.isLootMaster` | `false` | `/ola lootmaster` |

## File Changes

| File | Action | Responsibility |
|------|--------|---------------|
| `LootManager.lua` | **Create** | Loot detection, item classification, auto-pass/greed, pre-selection state, auto-roll execution |
| `LootPopup.lua` | **Create** | Popup UI: expandable item list, selection buttons, roll start button |
| `Sync.lua` | **Modify** | Add `PRE_ROLL` and `PRE_ROLL_SYNC` message handlers |
| `Events.lua` | **Modify** | Delegate `START_LOOT_ROLL` to LootManager; hook `/ola post` for auto-roll trigger |
| `ObisLoot.lua` | **Modify** | Init `lootPool` table, init `isLootMaster` setting |
| `ObisLootAddon.toc` | **Modify** | Add `LootManager.lua` and `LootPopup.lua` to load order |
| `classes.lua` | **Modify** | Add type annotations for `lootPool`, `preSelection`, sync payloads |

## Edge Cases

- **Duplicate items**: Same item drops twice → both `rollID`s stored in `rollIDs` array, `count` incremented. Pre-selections are shared (one selection per player per item, regardless of copy count).
- **Player without addon**: Can still `/roll` manually during the open roll window. Their roll is parsed from chat as before.
- **Loot master changes mid-raid**: Toggle `/ola lootmaster` on/off anytime. Only affects future loot drops.
- **Player joins mid-boss**: Gets `PRE_ROLL_SYNC` via existing sync request flow, sees current state.
- **New boss pull detection**: A `START_LOOT_ROLL` for an item not in `lootPool`, arriving more than 10 seconds after the last `START_LOOT_ROLL`, clears the pool. Items from the same boss arrive within seconds of each other.
- **No loot master in raid**: If nobody has `isLootMaster = true`, no auto-pass occurs. Players roll normally via WoW UI. The pre-selection popup still appears for addon users, but auto-roll won't fire without a `ROLL_START` message.
- **WoW roll timer**: `START_LOOT_ROLL` opens a ~20-30 second WoW roll window. Auto-pass/transmog fires immediately. Pre-selections happen during the time between loot detection and `/ola post`. Since all addon users auto-pass, the WoW roll resolves quickly (loot master wins by default), then the addon's own roll system takes over.

## Out of Scope

- Automatic winner determination (still manual via `/ola stop`)
- Loot council voting
- Item level filtering or class-based auto-pass rules
- Persisting pre-selections across sessions
