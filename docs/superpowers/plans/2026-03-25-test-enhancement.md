# Test Enhancement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extract pure logic from WoW-dependent files into Core.lua and add ~35 new test cases.

**Architecture:** Move pure functions (armor eligibility, set bonus priority, pre-roll summary, weekly reset math) into Core.lua. WoW-dependent files become thin wrappers calling WoW APIs then delegating to Core. Tests run standalone via `lua tests.lua`.

**Tech Stack:** Lua 5.1, WoW Addon API, Ace3, minimal test framework in tests.lua

---

### Task 1: Extract HasSetBonusPriority + tests

**Files:**
- Modify: `Core.lua:157` (before `-- Attach to addon`)
- Modify: `TokenManager.lua:239-245`
- Modify: `tests.lua:357` (before SUMMARY)

- [ ] **Step 1: Add Core.HasSetBonusPriority to Core.lua**

Insert before line 159 (`-- Attach to addon`):

```lua
---Check if gaining one more set piece would complete a set bonus (2pc or 4pc).
---@param currentPieces integer
---@return boolean
function Core.HasSetBonusPriority(currentPieces)
    return currentPieces == 1 or currentPieces == 3
end
```

- [ ] **Step 2: Add HasSetBonusPriority tests to tests.lua**

Insert before the SUMMARY section:

```lua

-- ===================== HasSetBonusPriority =====================
print("\n=== HasSetBonusPriority ===")

test("0 pieces: no bonus to complete", function()
    assertFalse(Core.HasSetBonusPriority(0))
end)

test("1 piece: completing 2pc", function()
    assertTrue(Core.HasSetBonusPriority(1))
end)

test("2 pieces: already have 2pc, not at 4pc threshold", function()
    assertFalse(Core.HasSetBonusPriority(2))
end)

test("3 pieces: completing 4pc", function()
    assertTrue(Core.HasSetBonusPriority(3))
end)

test("4 pieces: already have 4pc", function()
    assertFalse(Core.HasSetBonusPriority(4))
end)

test("5+ pieces: no bonus to complete", function()
    assertFalse(Core.HasSetBonusPriority(5))
end)
```

- [ ] **Step 3: Run tests**

Run: `lua5.1 tests.lua` (or `lua tests.lua` depending on system)
Expected: All tests pass including 6 new HasSetBonusPriority tests.

- [ ] **Step 4: Update TokenManager.lua to delegate to Core**

Replace `TokenManager.lua:239-245` — the `ObisLootAddon:HasSetBonusPriority` method — with:

```lua
---@param currentPieces integer
---@return boolean
function ObisLootAddon:HasSetBonusPriority(currentPieces)
    return self.Core.HasSetBonusPriority(currentPieces)
end
```

- [ ] **Step 5: Commit**

```bash
git add Core.lua TokenManager.lua tests.lua
git commit -m "feat: extract HasSetBonusPriority to Core.lua with 6 tests"
```

---

### Task 2: Extract CheckArmorEligibility + tests

**Files:**
- Modify: `Core.lua` (add data tables + function before `-- Attach to addon`)
- Modify: `TokenManager.lua:180-237`
- Modify: `tests.lua` (add tests before SUMMARY)

- [ ] **Step 1: Add armor data tables and CheckArmorEligibility to Core.lua**

Insert before `Core.HasSetBonusPriority` (or before `-- Attach to addon` if Task 1 not done yet):

```lua
---Class-to-armor-type mapping
Core.ARMOR_CLASSES = {
    WARRIOR     = "Plate",
    PALADIN     = "Plate",
    DEATHKNIGHT = "Plate",
    HUNTER      = "Mail",
    SHAMAN      = "Mail",
    EVOKER      = "Mail",
    ROGUE       = "Leather",
    DRUID       = "Leather",
    MONK        = "Leather",
    DEMONHUNTER = "Leather",
    MAGE        = "Cloth",
    WARLOCK     = "Cloth",
    PRIEST      = "Cloth",
}

---Localized armor subtype patterns (EN + DE)
Core.ARMOR_PATTERNS = {
    Plate   = { "Plate", "Platte" },
    Mail    = { "Mail", "Kette" },
    Leather = { "Leather", "Leder" },
    Cloth   = { "Cloth", "Stoff" },
}

---Check if a class can equip an item based on armor subtype string.
---Returns true for non-armor items (trinkets, rings, etc.) and unknown classes.
---@param className string? English class name (e.g. "WARRIOR")
---@param itemSubType string? Localized item subtype from GetItemInfo
---@return boolean
function Core.CheckArmorEligibility(className, itemSubType)
    if not className or not itemSubType or itemSubType == "" then return true end

    local classArmor = Core.ARMOR_CLASSES[className]
    if not classArmor then return true end

    local patterns = Core.ARMOR_PATTERNS[classArmor]
    if not patterns then return true end

    -- Check if it matches this class's armor type
    for _, pattern in ipairs(patterns) do
        if itemSubType == pattern then
            return true
        end
    end

    -- Check if it's an armor type at all (if not, it's a trinket/ring — equippable by all)
    for _, armorGroup in pairs(Core.ARMOR_PATTERNS) do
        for _, pattern in ipairs(armorGroup) do
            if itemSubType == pattern then
                return false -- It IS armor, just not this class's
            end
        end
    end

    return true -- Not an armor-type item
end
```

- [ ] **Step 2: Add CheckArmorEligibility tests**

Insert before SUMMARY:

```lua

-- ===================== CheckArmorEligibility =====================
print("\n=== CheckArmorEligibility ===")

test("Warrior can equip Plate", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Plate"))
end)

test("Warrior can equip Platte (German)", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Platte"))
end)

test("Warrior cannot equip Leather", function()
    assertFalse(Core.CheckArmorEligibility("WARRIOR", "Leather"))
end)

test("Mage can equip Cloth", function()
    assertTrue(Core.CheckArmorEligibility("MAGE", "Cloth"))
end)

test("Mage can equip Stoff (German)", function()
    assertTrue(Core.CheckArmorEligibility("MAGE", "Stoff"))
end)

test("any class can equip non-armor (Miscellaneous)", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Miscellaneous"))
end)

test("unknown class returns true (safe fallback)", function()
    assertTrue(Core.CheckArmorEligibility("BARD", "Plate"))
end)

test("nil className returns true", function()
    assertTrue(Core.CheckArmorEligibility(nil, "Plate"))
end)

test("empty itemSubType returns true", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", ""))
end)

test("nil itemSubType returns true", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", nil))
end)
```

- [ ] **Step 3: Run tests**

Expected: All tests pass including 9 new CheckArmorEligibility tests.

- [ ] **Step 4: Update TokenManager.lua to delegate to Core**

Replace `TokenManager.lua:180-237` (the `ObisLootAddon:IsClassEligibleForItem` method) with:

```lua
---Check if a class can equip an item based on armor type.
---@param className string English class name (e.g. "WARRIOR")
---@param itemLink string
---@return boolean
function ObisLootAddon:IsClassEligibleForItem(className, itemLink)
    local _, _, _, _, _, _, itemSubType = GetItemInfo(itemLink)
    if not itemSubType then return true end -- Data not loaded yet, assume eligible
    return self.Core.CheckArmorEligibility(className, itemSubType)
end
```

- [ ] **Step 5: Commit**

```bash
git add Core.lua TokenManager.lua tests.lua
git commit -m "feat: extract CheckArmorEligibility to Core.lua with 9 tests"
```

---

### Task 3: Extract BuildPreRollSummary + tests

**Files:**
- Modify: `Core.lua` (add function before `-- Attach to addon`)
- Modify: `LootPopup.lua:14-28`
- Modify: `tests.lua` (add tests before SUMMARY)

- [ ] **Step 1: Add Core.BuildPreRollSummary to Core.lua**

```lua
---Build summary text for pre-selections (e.g. "3 MS, 1 OS").
---@param preSelections {[string]: string} Map of playerGuid → selection
---@return string
function Core.BuildPreRollSummary(preSelections)
    local counts = { mainspec = 0, offspec = 0, transmog = 0, pass = 0 }
    for _, sel in pairs(preSelections) do
        if counts[sel] then
            counts[sel] = counts[sel] + 1
        end
    end
    local parts = {}
    if counts.mainspec > 0 then table.insert(parts, counts.mainspec .. " MS") end
    if counts.offspec > 0 then table.insert(parts, counts.offspec .. " OS") end
    if counts.transmog > 0 then table.insert(parts, counts.transmog .. " TMog") end
    if counts.pass > 0 then table.insert(parts, counts.pass .. " Pass") end
    if #parts == 0 then return "" end
    return table.concat(parts, ", ")
end
```

- [ ] **Step 2: Add BuildPreRollSummary tests**

```lua

-- ===================== BuildPreRollSummary =====================
print("\n=== BuildPreRollSummary ===")

test("empty selections returns empty string", function()
    assertEqual(Core.BuildPreRollSummary({}), "")
end)

test("single mainspec", function()
    assertEqual(Core.BuildPreRollSummary({ ["guid-A"] = "mainspec" }), "1 MS")
end)

test("mixed selections", function()
    local sel = {
        ["guid-A"] = "mainspec",
        ["guid-B"] = "mainspec",
        ["guid-C"] = "offspec",
        ["guid-D"] = "transmog",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "2 MS, 1 OS, 1 TMog")
end)

test("all pass", function()
    local sel = {
        ["guid-A"] = "pass",
        ["guid-B"] = "pass",
        ["guid-C"] = "pass",
        ["guid-D"] = "pass",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "4 Pass")
end)

test("unknown selection key is silently ignored", function()
    local sel = {
        ["guid-A"] = "mainspec",
        ["guid-B"] = "bogus",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "1 MS")
end)
```

- [ ] **Step 3: Run tests**

Expected: All pass including 5 new BuildPreRollSummary tests.

- [ ] **Step 4: Update LootPopup.lua to delegate to Core**

Replace `LootPopup.lua:14-28` (the local `BuildSummary` function) with:

```lua
---Build the summary text for pre-selections (e.g. "3 MS, 1 OS")
---@param preSelections {[string]: string}
---@return string
local function BuildSummary(preSelections)
    return Core.BuildPreRollSummary(preSelections)
end
```

- [ ] **Step 5: Commit**

```bash
git add Core.lua LootPopup.lua tests.lua
git commit -m "feat: extract BuildPreRollSummary to Core.lua with 5 tests"
```

---

### Task 4: Extract ComputeWeekStart + tests

**Files:**
- Modify: `Core.lua` (add function before `-- Attach to addon`)
- Modify: `Events.lua:161-170`
- Modify: `tests.lua` (add tests before SUMMARY)

- [ ] **Step 1: Add Core.ComputeWeekStart to Core.lua**

```lua
---Compute the timestamp of the start of the current WoW weekly reset period.
---@param serverTime integer Current server time (epoch seconds)
---@param secondsUntilReset integer Seconds until the next weekly reset
---@return integer weekStart Epoch timestamp of when this reset week began
function Core.ComputeWeekStart(serverTime, secondsUntilReset)
    return serverTime + secondsUntilReset - (7 * 24 * 60 * 60)
end
```

- [ ] **Step 2: Add ComputeWeekStart tests**

```lua

-- ===================== ComputeWeekStart =====================
print("\n=== ComputeWeekStart ===")

test("known timestamp mid-week", function()
    -- Server time: Wednesday 12:00, reset in 6 days
    local serverTime = 1742900000
    local sixDays = 6 * 24 * 60 * 60
    local expected = serverTime + sixDays - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, sixDays), expected)
end)

test("just after reset (secondsUntilReset ~ 7 days)", function()
    local serverTime = 1742900000
    local almostSevenDays = 7 * 24 * 60 * 60 - 60 -- 1 minute after reset
    local expected = serverTime + almostSevenDays - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, almostSevenDays), expected)
    -- weekStart should be ~ serverTime - 60 (just before current time)
    assertTrue(expected < serverTime, "weekStart before serverTime")
end)

test("just before reset (secondsUntilReset ~ 0)", function()
    local serverTime = 1742900000
    local almostZero = 60 -- 1 minute before reset
    local expected = serverTime + almostZero - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, almostZero), expected)
    -- weekStart should be ~ 7 days ago
    assertTrue(serverTime - expected > 6 * 24 * 60 * 60, "weekStart ~7 days ago")
end)
```

- [ ] **Step 3: Run tests**

Expected: All pass including 3 new ComputeWeekStart tests.

- [ ] **Step 4: Update Events.lua GetWeeklyId to delegate to Core**

Replace `Events.lua:166-168` (the three lines inside `GetWeeklyId` that compute `weekStart`):

```lua
    -- Old:
    -- local now = GetServerTime()
    -- local secondsUntilReset = C_DateAndTime.GetSecondsUntilWeeklyReset()
    -- local weekStart = now + secondsUntilReset - (7 * 24 * 60 * 60)

    -- New:
    local now = GetServerTime()
    local secondsUntilReset = C_DateAndTime.GetSecondsUntilWeeklyReset()
    local weekStart = Core.ComputeWeekStart(now, secondsUntilReset)
```

Note: The `Core` local is already available at `Events.lua:4`.

- [ ] **Step 5: Commit**

```bash
git add Core.lua Events.lua tests.lua
git commit -m "feat: extract ComputeWeekStart to Core.lua with 3 tests"
```

---

### Task 5: Fix isToken to always be boolean

**Files:**
- Modify: `classes.lua:20,65`
- Modify: `LootManager.lua:52-55,60`
- Modify: `Events.lua:327-333`

- [ ] **Step 1: Update type annotations in classes.lua**

Change line 20 from `---@field isToken boolean?` to `---@field isToken boolean`.
Change line 65 from `---@field isToken boolean?` to `---@field isToken boolean`.

- [ ] **Step 2: Fix AddToLootPool in LootManager.lua**

Replace `LootManager.lua:51-63` (the first branch of `AddToLootPool`) with this contiguous block:

```lua
    if not self.lootPool[itemLink] then
        local isToken, setName = self:IsSetItem(itemLink)
        self.lootPool[itemLink] = {
            rollIDs = { rollID },
            count = 1,
            preSelections = {},
            isToken = isToken,
            setName = setName,
            tokenInfo = {},
        }
        -- If it's a token, start inspecting raid members for set piece data
        if isToken and setName then
            self:InspectRaidForToken(itemLink, setName)
        end
```

- [ ] **Step 3: Fix /ola post manual path in Events.lua**

Replace `Events.lua:327-333` — the manual loot pool creation in the `post` command:

```lua
        if not ObisLootAddon.lootPool[item] then
            local isToken, setName = ObisLootAddon:IsSetItem(item)
            ObisLootAddon.lootPool[item] = {
                rollIDs = {},
                count = count,
                preSelections = {},
                isToken = isToken,
                setName = setName,
                tokenInfo = {},
            }
        end
```

- [ ] **Step 4: Commit**

```bash
git add classes.lua LootManager.lua Events.lua
git commit -m "fix: isToken always boolean, classify items regardless of tokenHandling"
```

---

### Task 6: Add GetCountWins token filter tests

**Files:**
- Modify: `tests.lua` (add tests after existing GetCountWins section, before ErmittleGewinner)

- [ ] **Step 1: Add token filter tests**

Insert after the existing GetCountWins tests (after line 202):

```lua

test("isToken=true only counts token item wins", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, true), 1, "only token wins")
end)

test("isToken=false only counts non-token item wins", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 1, "only normal wins")
end)

test("isToken=nil counts all wins (no filter)", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, nil), 2, "all wins")
end)

test("token win does not inflate non-token count", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = {
                makeRoll(makePlayer("A", "guid-A"), 90, "mainspec"),
                makeRoll(makePlayer("A", "guid-A"), 80, "mainspec"),
            },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 0, "no non-token wins")
end)

test("mixed items counted correctly per filter", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 85, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 70, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, true), 2, "2 token wins")
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 1, "1 normal win")
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, nil), 3, "3 total")
end)
```

- [ ] **Step 2: Run tests**

Expected: All pass including 5 new token filter tests.

- [ ] **Step 3: Commit**

```bash
git add tests.lua
git commit -m "test: add GetCountWins token filter tests"
```

---

### Task 7: Add ErmittleGewinner token filter + edge case tests

**Files:**
- Modify: `tests.lua` (add tests after existing ErmittleGewinner section)

- [ ] **Step 1: Add token filter and edge case tests**

Insert after existing ErmittleGewinner tests (after line 277):

```lua

test("separate pools: token-heavy player has 0 wins for normal items", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 95, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
    }
    -- A has 2 token wins but 0 normal wins; B has 0 wins total
    -- With isToken=false filter, both have 0 wins — higher roll wins
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, false)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "A", "A wins (token wins don't count)")
end)

test("nil filter behaves like original (no regression)", function()
    local items = {
        ["item1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, nil)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "B", "B wins (A has prior win, nil counts all)")
end)

test("single roller wins automatically", function()
    local items = { ["item1"] = { gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 42, "mainspec"),
    }
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "A")
end)

test("three-way tie returns first two (adjacent pair logic)", function()
    local items = { ["item1"] = { gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 75, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 75, "mainspec"),
        makeRoll(makePlayer("C", "guid-C", true), 75, "mainspec"),
    }
    -- Note: SortRolls returns false for equal rolls, so input order is preserved
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    -- Adjacent-pair algorithm: A and B tie → both added, count >= 1 → loop breaks
    -- C is not compared. This is known behavior.
    assertEqual(#winners, 2, "A and B returned as draw")
end)

test("token wins give priority for normal items with isToken=false", function()
    -- A won 1 normal item, B won 2 token items
    -- Rolling for a normal item (isToken=false): A has 1 win, B has 0
    local items = {
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("B", "guid-B"), 85, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("B", "guid-B"), 80, "mainspec") },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, false)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "B", "B wins (0 normal wins vs A's 1)")
end)
```

- [ ] **Step 2: Run tests**

Expected: All pass including 5 new ErmittleGewinner tests.

- [ ] **Step 3: Commit**

```bash
git add tests.lua
git commit -m "test: add ErmittleGewinner token filter and edge case tests"
```

---

### Task 8: Update existing test fixtures with isToken field

**Files:**
- Modify: `tests.lua` (update existing GetCountWins and ErmittleGewinner test data)

- [ ] **Step 1: Add isToken to existing test item fixtures**

The existing tests use item fixtures without `isToken`. Since the field is now always `boolean`, update fixtures to be explicit. Search for `gewinner = {` in test fixture `items` tables and add `isToken = false` to each item.

Existing fixtures to update:

- Line 177: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 183: `["item2"] = {` → add `isToken = false,` before `gewinner`
- Line 200: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 209: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 221: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 233: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 250: `["item1"] = {` → add `isToken = false,` before `gewinner`
- Line 264: `["item1"] = {` → add `isToken = false,` before `gewinner`

Note: The filter code `isToken == nil or ...` means these tests still pass without the field, but being explicit ensures they exercise the right code paths.

- [ ] **Step 2: Run tests**

Expected: All tests still pass.

- [ ] **Step 3: Commit**

```bash
git add tests.lua
git commit -m "test: add isToken field to existing test fixtures"
```

---

### Task 9: Final verification

- [ ] **Step 1: Run full test suite**

Run: `lua5.1 tests.lua`
Expected output: `=== Results: NN/NN passed, 0 failed ===` (approximately 70 total tests)

- [ ] **Step 2: Verify all files are consistent**

Quick check: grep for `isToken or nil` in the codebase — should have 0 matches (all replaced with `isToken = isToken` or explicit `isToken = false/true`).

Run: `grep -r "isToken or nil" *.lua`
Expected: No matches.

- [ ] **Step 3: Commit any remaining fixes**

If step 2 found issues, fix and commit. Otherwise, done.
