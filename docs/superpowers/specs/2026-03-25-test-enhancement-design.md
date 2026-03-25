# Enhanced Test Coverage: Extract Pure Logic & Add Test Cases

## Goal

Extract pure logic currently embedded in WoW-dependent files into Core.lua so it can be tested standalone. Add ~35 new test cases covering token handling, armor eligibility, pre-roll summaries, and weekly reset calculation.

## Approach

Move pure functions into Core.lua (the existing "no WoW API" module). WoW-dependent files become thin wrappers that call APIs then delegate to Core.

## Extractions

### 1. From TokenManager.lua → Core.lua

**Static data tables:**
```lua
Core.ARMOR_CLASSES = {
    WARRIOR = "Plate", PALADIN = "Plate", DEATHKNIGHT = "Plate",
    HUNTER = "Mail", SHAMAN = "Mail", EVOKER = "Mail",
    ROGUE = "Leather", DRUID = "Leather", MONK = "Leather", DEMONHUNTER = "Leather",
    MAGE = "Cloth", WARLOCK = "Cloth", PRIEST = "Cloth",
}

Core.ARMOR_PATTERNS = {
    Plate   = { "Plate", "Platte" },
    Mail    = { "Mail", "Kette" },
    Leather = { "Leather", "Leder" },
    Cloth   = { "Cloth", "Stoff" },
}
```

**`Core.HasSetBonusPriority(currentPieces) → boolean`**
- Extracted from `ObisLootAddon:HasSetBonusPriority`
- Returns true when `currentPieces == 1 or currentPieces == 3`

**`Core.CheckArmorEligibility(className, itemSubType) → boolean`**
- Extracted from `ObisLootAddon:IsClassEligibleForItem`
- Pure lookup: given a class name and the item's subtype string, returns whether the class can equip it
- TokenManager.lua calls `GetItemInfo(itemLink)` to get `itemSubType`, then delegates to `Core.CheckArmorEligibility`

### 2. From LootPopup.lua → Core.lua

**`Core.BuildPreRollSummary(preSelections) → string`**
- Extracted from local `BuildSummary`
- Counts selections and returns formatted string like `"3 MS, 1 OS"`

### 3. From Events.lua → Core.lua

**`Core.ComputeWeekStart(serverTime, secondsUntilReset) → number`**
- Extracted from `GetWeeklyId`
- Pure math: `serverTime + secondsUntilReset - (7 * 24 * 60 * 60)`
- Events.lua calls WoW APIs to get inputs, then delegates to Core

## Item isToken Field

Change `isToken` from `boolean?` to `boolean` on the item data model. Always classify items regardless of `tokenHandling` setting. The setting only controls whether `ErmittleGewinner` uses separate pools — the data is always complete.

- `AddToLootPool`: always call `IsSetItem` (WoW-side), store `isToken = true/false` (remove `isToken or nil`)
- `GetCountWins` filter param remains `boolean?` (nil = count all)
- Both `itemRoll.isToken` and `lootPoolEntry.isToken` in classes.lua change from `boolean?` to `boolean`
- `/ola post` path in Events.lua must call `IsSetItem(itemLink)` when creating manual loot pool entries (tokens can be posted manually)
- `StartLootRoll` in LootManager.lua: `self.lootPool[itemLink].isToken or false` naturally works since pool now stores `false` instead of `nil`

**Behavioral change in `ErgebnisseAusgeben`:** Currently, non-token items have `isToken = nil`, so `tokenFilter` stays `nil` (count all wins). After the change, non-token items have `isToken = false`, so `tokenFilter = false` (count only non-token wins). This is the intended separate-pools behavior — a bug fix, not a regression.

**SavedVariables backward compat:** Old data may have `isToken = nil`. The `GetCountWins` filter handles this correctly: `(nil == true) == false` is `true`, so old nil-items are counted as non-token items.

## New Test Cases

### GetCountWins with token filter (~5 tests)
- `isToken=true` only counts token item wins
- `isToken=false` only counts non-token item wins
- `isToken=nil` counts all wins (backward compat)
- Token win doesn't inflate non-token count
- Mixed items with both token and non-token wins

### ErmittleGewinner with token filter (~5 tests)
- Player with token wins still gets priority on non-token rolls
- Separate pools: token-heavy player treated as 0 wins for normal items
- nil filter behaves identically to original (no regression)
- Single roller wins automatically
- Three-way tie at same roll value returns first two (adjacent-pair algorithm, known behavior)

### HasSetBonusPriority (~6 tests)
- 0 pieces → false
- 1 piece → true (completing 2pc)
- 2 pieces → false
- 3 pieces → true (completing 4pc)
- 4 pieces → false
- 5+ pieces → false (edge case, no bonus to complete)

### CheckArmorEligibility (~8 tests)
- Warrior + "Plate" → true
- Warrior + "Platte" (German) → true
- Warrior + "Leather" → false
- Mage + "Cloth" → true
- Mage + "Stoff" (German) → true
- Any class + non-armor subtype (e.g. "Miscellaneous") → true (trinket/ring)
- Unknown class → true (safe fallback)
- nil className → true
- Empty string itemSubType → true (not an armor type)

### BuildPreRollSummary (~5 tests)
- Empty selections → ""
- Single mainspec → "1 MS"
- Mixed selections → "2 MS, 1 OS, 1 TMog"
- All pass → "4 Pass"
- Unknown selection key → silently ignored

### ComputeWeekStart (~3 tests)
- Known timestamp with known seconds-until-reset → expected week start
- Just after reset (secondsUntilReset ≈ 7 days) → same week start
- Just before reset (secondsUntilReset ≈ 0) → same week start

## Files Changed

| File | Change |
|---|---|
| `Core.lua` | Add extracted functions + data tables |
| `TokenManager.lua` | Replace inline logic with `Core.*` calls |
| `LootPopup.lua` | Replace local `BuildSummary` with `Core.BuildPreRollSummary` |
| `Events.lua` | Replace inline week math with `Core.ComputeWeekStart`; call `IsSetItem` in `/ola post` manual pool entry (tokens can be posted manually too) |
| `LootManager.lua` | Always classify `isToken` (remove conditional) |
| `classes.lua` | Change `isToken` from `boolean?` to `boolean` on both `itemRoll` and `lootPoolEntry` |
| `tests.lua` | Add ~35 new test cases; update existing fixtures to include `isToken` fields |
