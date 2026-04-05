# Tertiary/Socket Variant Grouping — Design Spec

## Problem

WoW item links include bonus IDs for tertiary stats (Leech, Speed, Avoidance, Indestructible) and sockets. When a boss drops the same base item twice — once plain, once with Leech — the addon treats them as two separate items with separate rolls. Users expect them grouped: one roll for both, higher roller gets the better variant.

## Solution

Items sharing the same base `itemID` (first numeric field in the item link) are grouped into a single item entry. One shared roll determines winners. After winners are decided, variants are ranked by bonus count (more bonus IDs = better) and assigned to winners in roll order.

---

## Data Model

### Item link anatomy

WoW item links follow this pattern:
```
|Hitem:itemID:enchant:gem1:gem2:gem3:gem4:suffixID:uniqueID:level:specID:upgradeType:instanceDifficulty:numBonusIDs:bonusID1:bonusID2:...|h[Name]|r
```

The `itemID` (first field after `item:`) identifies the base item. `numBonusIDs` and the subsequent bonus IDs encode tertiary stats, sockets, warforging, etc. Two items with the same `itemID` but different bonus IDs are variants of the same base item.

### `variants` field on itemData

Each item entry in `currentId.items` gains a `variants` array:

```lua
---@class itemVariant
---@field link string       -- Full item link for this variant
---@field bonusCount integer -- Number of bonus IDs (higher = better variant)

-- itemData.variants example:
{
    { link = "|Hitem:123:...:5:1808:40:...|h[Helm]|r", bonusCount = 5 },  -- leech+socket
    { link = "|Hitem:123:...:4:42:...|h[Helm]|r",       bonusCount = 4 },  -- speed only
    { link = "|Hitem:123:...:3:...|h[Helm]|r",           bonusCount = 3 },  -- plain
}
```

The key in the `items` table remains the first itemLink encountered (backward compatible). Subsequent variants of the same base item increment `count` and append to `variants`.

### `variantLink` field on gewinner entries

After winners are determined, each winner entry gains a `variantLink` field:

```lua
gewinner[i] = {
    player = playerObj,
    roll = 85,
    rollArt = "mainspec",
    variantLink = "|Hitem:123:...:5:1808:40:...|h[Helm]|r",  -- assigned variant
}
```

When `variantLink` is nil (legacy data, single-variant items), the item's key link is used as fallback.

---

## Pure Logic Functions (Core.lua)

### `Core.ExtractItemID(itemLink)`

Extracts the base itemID from a WoW item link string.

```lua
---@param itemLink string
---@return string? itemID  -- as string for safe table keying
function Core.ExtractItemID(itemLink)
    local id = string.match(itemLink, "|Hitem:(%d+):")
    return id
end
```

Returns `nil` for malformed links.

### `Core.CountBonusIDs(itemLink)`

Counts the number of bonus IDs encoded in the item link.

```lua
---@param itemLink string
---@return integer bonusCount
function Core.CountBonusIDs(itemLink)
    -- Extract the numBonusIDs field (13th colon-separated field in the item: portion)
    local itemString = string.match(itemLink, "|Hitem:([^|]+)|")
    if not itemString then return 0 end
    local fields = {}
    for field in string.gmatch(itemString, "([^:]*):?") do
        table.insert(fields, field)
    end
    -- Field 13 (1-indexed) is numBonusIDs
    local numBonuses = tonumber(fields[13]) or 0
    return numBonuses
end
```

### `Core.AssignVariantsToWinners(gewinner, variants)`

After `ErmittleGewinner` returns winners, assign variants by rank:

```lua
---@param gewinner roll[]  -- winners in priority order
---@param variants itemVariant[]  -- all variants for this item
function Core.AssignVariantsToWinners(gewinner, variants)
    -- Sort variants: most bonus IDs first (best variant = index 1)
    local sorted = {}
    for i, v in ipairs(variants) do sorted[i] = v end
    table.sort(sorted, function(a, b) return a.bonusCount > b.bonusCount end)

    -- Assign: winner #1 gets best variant, winner #2 gets second best, etc.
    for i, winner in ipairs(gewinner) do
        if sorted[i] then
            winner.variantLink = sorted[i].link
        end
    end
end
```

**Note:** When two variants have equal `bonusCount` (e.g. one has Leech, one has a Socket — both add one bonus ID), the sort order is not stable. This is acceptable because both variants are equally enhanced; neither is strictly better.

---

## Event Handling Changes (Events.lua)

### `START_LOOT_ROLL` — variant-aware item grouping

When a loot roll fires, instead of keying solely by `itemLink`:

1. Extract `itemID` via `Core.ExtractItemID(itemLink)`
2. Scan `self.currentId.items` for any existing entry whose first variant has the same `itemID`
3. If found: increment `count`, append new variant `{ link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) }`
4. If not found: create new entry as before, with `variants = { { link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) } }`

The lookup needs a helper to find the existing key:

```lua
---Find the item key in currentId.items that shares the same base itemID.
---@param itemID string
---@return string? existingKey  -- the itemLink key of the existing entry
local function FindVariantKey(itemID)
    for key, _ in pairs(ObisLootAddon.currentId.items) do
        if Core.ExtractItemID(key) == itemID then
            return key
        end
    end
    return nil
end
```

### `ErgebnisseAusgeben` — variant assignment after winner determination

After `Core.ErmittleGewinner` returns winners, call `Core.AssignVariantsToWinners`:

```lua
local gewinner = Core.ErmittleGewinner(itemData.rolls, itemData.count, self.currentId.items, tokenFilter)

-- Assign variants to winners (best variant to highest-priority winner)
if itemData.variants and #itemData.variants > 1 then
    Core.AssignVariantsToWinners(gewinner, itemData.variants)
end
```

When announcing in raid chat, use `winner.variantLink or self.currentItem` so each winner sees which specific variant they won.

### `/ola reroll` — preserve variants

The reroll handler in Events.lua replaces the item entry with a fresh table. The `variants` field must be preserved alongside `count`, `isToken`, and `bossName`:

```lua
ObisLootAddon.currentId.items[ObisLootAddon.currentItem] = {
    count    = origItem.count,
    gewinner = {},
    rolls    = {},
    isToken  = origItem.isToken,
    bossName = origItem.bossName,
    variants = origItem.variants,   -- preserve variant data
}
```

Without this, post-reroll winner assignment cannot assign variant links.

---

## Loot Pool Changes (LootManager.lua)

### `AddToLootPool` — variant-aware grouping

Same logic as `START_LOOT_ROLL`: check if another pool entry shares the same `itemID`. If so, increment its count and add the rollID. If not, create a new entry.

```lua
function ObisLootAddon:AddToLootPool(itemLink, rollID)
    local itemID = Core.ExtractItemID(itemLink)

    -- Check for existing variant group
    local existingKey = nil
    if itemID then
        for key, entry in pairs(self.lootPool) do
            if Core.ExtractItemID(key) == itemID and key ~= itemLink then
                existingKey = key
                break
            end
        end
    end

    if existingKey then
        table.insert(self.lootPool[existingKey].rollIDs, rollID)
        self.lootPool[existingKey].count = self.lootPool[existingKey].count + 1
    elseif not self.lootPool[itemLink] then
        -- new entry (existing logic + isToken/setName)
        ...
    else
        -- exact same link, existing logic
        ...
    end

    self:UpdateLootPopup()
end
```

---

## Trade Changes (TradeAssistant.lua)

### Multi-item trading

The WoW trade window supports 6 item slots. The current code only uses slot 1 and trades one item at a time. The new design places **all untraded items for the same winner** into the trade window at once.

### `pendingTrades` — replaces `pendingTrade` (plural)

Instead of tracking a single pending item, track a list of items being traded:

```lua
---@class pendingTradeEntry
---@field groupKey string       -- key in currentId.items (for MarkAsTraded)
---@field variantLink string    -- specific item link (for FindItemInBags)
---@field winnerGuid string     -- winner's GUID (for MarkAsTraded)

self.pendingTrades = {
    winnerName = winnerName,
    items = {}  -- pendingTradeEntry[]
}
```

### `GetUntradedItemsForWinner(winnerName)` — new helper

Scan `currentId.items` for all items where `winnerName` is a winner and the item is not yet traded to them:

```lua
---@param winnerName string
---@return pendingTradeEntry[]
function ObisLootAddon:GetUntradedItemsForWinner(winnerName)
    local result = {}
    for groupKey, itemData in pairs(self.currentId.items) do
        if itemData.gewinner then
            for _, winner in ipairs(itemData.gewinner) do
                if winner.player.name == winnerName then
                    if not self:IsTraded(groupKey, winner.player.guid) then
                        table.insert(result, {
                            groupKey    = groupKey,
                            variantLink = winner.variantLink or groupKey,
                            winnerGuid  = winner.player.guid,
                        })
                    end
                end
            end
        end
    end
    return result
end
```

### `StartTrade` — collect all untraded items

When `StartTrade` is called (from any single trade button), it collects ALL untraded items for that winner and stores them in `pendingTrades`:

```lua
function ObisLootAddon:StartTrade(winnerName, itemLink)
    -- ... existing validation (manager, unit, range) ...

    local items = self:GetUntradedItemsForWinner(winnerName)
    if #items == 0 then
        self:Print("Keine ungehandelten Items für " .. winnerName)
        return
    end

    -- Cap at 6 (max trade slots)
    if #items > 6 then
        items = { unpack(items, 1, 6) }
    end

    self.pendingTrades = {
        winnerName = winnerName,
        items = items,
    }

    InitiateTrade(unit)
end
```

### `PlaceTradeItem` — place all items into trade slots

On `TRADE_SHOW`, iterate through `pendingTrades.items` and place each into sequential trade slots:

```lua
function ObisLootAddon:PlaceTradeItem()
    if not self.pendingTrades then return end

    for i, entry in ipairs(self.pendingTrades.items) do
        if i > 6 then break end  -- max 6 trade slots
        local bag, slot = self:FindItemInBags(entry.variantLink)
        if bag and slot then
            C_Container.PickupContainerItem(bag, slot)
            ClickTradeButton(i)
            self:Print("Slot " .. i .. ": " .. entry.variantLink)
        else
            self:Print("Nicht gefunden: " .. entry.variantLink)
        end
    end
end
```

### `UI_INFO_MESSAGE` — mark all placed items as traded

On successful trade completion, mark ALL items in `pendingTrades` as traded:

```lua
function ObisLootAddon:UI_INFO_MESSAGE(_, _, msg)
    if msg == ERR_TRADE_COMPLETE and self.pendingTrades then
        for _, entry in ipairs(self.pendingTrades.items) do
            self:MarkAsTraded(entry.groupKey, entry.winnerGuid)
        end
    end
end
```

Since each `pendingTradeEntry` already carries `groupKey` and `winnerGuid`, no need to search for them.

### `TRADE_CLOSED` — clear pending state

```lua
function ObisLootAddon:TRADE_CLOSED()
    self.pendingTrades = nil
end
```

### Adding items to an already-open trade window

If the trade window is already open (e.g. the player opened it manually or clicked a second trade button while the window is up), detect this and add the new item to the next available slot:

```lua
-- In StartTrade, if trade window is already open with the same person:
if TradeFrame and TradeFrame:IsShown() then
    local targetName = GetUnitName("NPC", false) or UnitName("NPC")
    if targetName and Ambiguate(targetName, "none") == winnerName then
        -- Add to existing pendingTrades and place in next slot
        local items = self:GetUntradedItemsForWinner(winnerName)
        self.pendingTrades = { winnerName = winnerName, items = items }
        -- Place only the newly added items
        self:PlaceTradeItem()
        return
    end
end
```

The `FindItemInBags` function itself stays unchanged — it already does exact `hyperlink` matching.

---

## UI Changes (BossLootPanel.lua)

### Item display

When an item has multiple variants, show a small indicator. In `CreateItemLabel` or the row creation, if `itemData.variants and #itemData.variants > 1`:
- Show the item name (from the primary link) with a variant count indicator

### Resolved rows

In `CreateResolvedRow`, when `winner.variantLink` exists and differs from the group key, show the variant link (so the tooltip shows the correct tertiary/socket info for that specific winner).

---

## Sync Compatibility

### `BroadcastWinners` payload

Add `variants` to the WINNERS payload:

```lua
payload = {
    type = "WINNERS",
    ...
    variants = itemData.variants,  -- include variant data
}
```

### `HandleWinnersSync`

When receiving, merge `variants` into local data for both branches:

**Item already exists locally:**
```lua
if payload.variants then
    itemData.variants = payload.variants
end
```

**Item not yet known locally** (new item creation path):
```lua
self.currentId.items[payload.itemLink] = {
    count    = payload.count or #payload.gewinner,
    rolls    = {},
    gewinner = payload.gewinner,
    traded   = payload.traded,
    bossName = payload.bossName,
    variants = payload.variants,   -- include variants for grouped items
}
```

### `BroadcastFullSync` / `HandleFullSync`

Already sends full `items` table, which now includes `variants`. No changes needed — variants are part of `itemData`.

---

## Type Definitions (classes.lua)

Update `classes.lua` with:
- New `---@class itemVariant` with fields `link` (string) and `bonusCount` (integer)
- Add `---@field variants itemVariant[]?` to the item data class
- Add `---@field variantLink string?` to the roll/gewinner class
- Add `---@field variants itemVariant[]?` to `syncWinnersPayload`

---

## Backward Compatibility

- Items without `variants` field continue to work (single variant, no assignment needed)
- `winner.variantLink` defaults to `nil`; all code that uses it falls back to the item key link
- No SavedVariables migration needed — old data just lacks `variants`/`variantLink` fields

---

## Test Plan (Core.lua additions)

All new functions are pure (no WoW API), testable in `tests.lua`:

| Test | Input | Expected |
|------|-------|----------|
| `ExtractItemID` — normal link | `\|Hitem:12345:0:...\|h[Name]\|r` | `"12345"` |
| `ExtractItemID` — nil | `nil` | `nil` |
| `ExtractItemID` — malformed | `"not a link"` | `nil` |
| `CountBonusIDs` — 0 bonuses | link with `...:0:...\|h` | `0` |
| `CountBonusIDs` — 3 bonuses | link with `...:3:1808:40:42:...\|h` | `3` |
| `CountBonusIDs` — malformed | `"bad"` | `0` |
| `AssignVariantsToWinners` — 2 winners, 2 variants | winners=[A(roll:90), B(roll:50)], variants=[{bc:3}, {bc:5}] | A gets bc:5, B gets bc:3 |
| `AssignVariantsToWinners` — 1 winner, 2 variants | winners=[A], variants=[{bc:3}, {bc:5}] | A gets bc:5 |
| `AssignVariantsToWinners` — empty variants | winners=[A], variants=[] | no variantLink set |
| `FindVariantKey` (via START_LOOT_ROLL) | second variant of same itemID | groups under first key |
