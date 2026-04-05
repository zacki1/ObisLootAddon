# Variant Grouping & Multi-Item Trade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Group item variants (tertiary stats/sockets) into single rolls with best-variant-to-highest-roller assignment, and batch all untraded items into one trade window.

**Architecture:** New pure functions in Core.lua (ExtractItemID, CountBonusIDs, AssignVariantsToWinners) enable variant grouping. Events.lua and LootManager.lua use these to group items on detection. TradeAssistant.lua is rewritten to support multi-item trades. Sync.lua and BossLootPanel.lua receive minor updates for variant data propagation and display.

**Tech Stack:** Lua, Ace3 (AceGUI, AceComm), WoW API

**Spec:** `docs/superpowers/specs/2026-04-04-variant-grouping-design.md`

---

## File Map

| Action | File | Responsibility |
|--------|------|----------------|
| Modify | `Core.lua:265` | Add `ExtractItemID`, `CountBonusIDs`, `AssignVariantsToWinners`, `FindVariantKey` |
| Modify | `tests.lua:709` | Add tests for all three new Core functions |
| Modify | `classes.lua` | Add `itemVariant` class, `variants`/`variantLink` fields |
| Modify | `Events.lua:116-142` | Variant-aware `START_LOOT_ROLL`, variant assignment in `ErgebnisseAusgeben` |
| Modify | `Events.lua:374-380` | Preserve `variants` in `/ola reroll` |
| Modify | `LootManager.lua:50-71` | Variant-aware `AddToLootPool` |
| Modify | `TradeAssistant.lua` | Full rewrite: multi-item trade, `GetUntradedItemsForWinner` |
| Modify | `Sync.lua:13-31,179-201` | Add `variants` to broadcast/receive |
| Modify | `BossLootPanel.lua:449-590` | Show `variantLink` in resolved rows |

---

### Task 1: Core pure functions + tests

**Files:**
- Modify: `Core.lua` (before the `if ObisLootAddon` block at line 266)
- Modify: `tests.lua` (append after line 709)

- [ ] **Step 1: Write failing tests for `ExtractItemID`**

Insert into `tests.lua` **before** the summary block (line 711). The summary block (`-- ===================== SUMMARY =====================` and the two lines after it: `print(...)` and `if failed > 0 then os.exit(1) end`) must remain at the very end of the file after all tests. Insert new tests at line 711, pushing the summary block down:

```lua

-- ===================== ExtractItemID =====================
print("\n=== ExtractItemID ===")

test("extracts itemID from a standard link", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Test Item]|r"
    assertEqual(Core.ExtractItemID(link), "12345")
end)

test("extracts itemID from a link with bonus IDs", function()
    local link = "|Hitem:98765:0:0:0:0:0:0:0:80:0:0:0:3:1808:40:42|h[Fancy Helm]|r"
    assertEqual(Core.ExtractItemID(link), "98765")
end)

test("returns nil for malformed string", function()
    assertNil(Core.ExtractItemID("not a link"))
end)

test("returns nil for nil input", function()
    assertNil(Core.ExtractItemID(nil))
end)
```

- [ ] **Step 2: Run tests — verify they fail**

Run: `lua tests.lua`
Expected: FAIL with "attempt to index a nil value" or similar (function doesn't exist yet)

- [ ] **Step 3: Implement `ExtractItemID` in Core.lua**

Add before the `if ObisLootAddon` block (before line 266):

```lua
---Extract the base itemID from a WoW item link string.
---@param itemLink string?
---@return string? itemID
function Core.ExtractItemID(itemLink)
    if not itemLink then return nil end
    local id = string.match(itemLink, "|Hitem:(%d+):")
    return id
end
```

- [ ] **Step 4: Run tests — verify ExtractItemID passes**

Run: `lua tests.lua`
Expected: All ExtractItemID tests PASS

- [ ] **Step 5: Write failing tests for `CountBonusIDs`**

Insert before the summary block in `tests.lua`:

```lua

-- ===================== CountBonusIDs =====================
print("\n=== CountBonusIDs ===")

test("returns 0 for a link with 0 bonus IDs", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 0)
end)

test("returns 3 for a link with 3 bonus IDs", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:3:1808:40:42|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 3)
end)

test("returns 1 for a link with 1 bonus ID", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:1:41|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 1)
end)

test("returns 0 for malformed string", function()
    assertEqual(Core.CountBonusIDs("bad"), 0)
end)

test("returns 0 for nil input", function()
    assertEqual(Core.CountBonusIDs(nil), 0)
end)
```

- [ ] **Step 6: Implement `CountBonusIDs` in Core.lua**

Add after `ExtractItemID`:

```lua
---Count the number of bonus IDs encoded in a WoW item link.
---@param itemLink string?
---@return integer bonusCount
function Core.CountBonusIDs(itemLink)
    if not itemLink then return 0 end
    local itemString = string.match(itemLink, "|Hitem:([^|]+)|")
    if not itemString then return 0 end
    local fields = {}
    for field in string.gmatch(itemString, "([^:]*):?") do
        table.insert(fields, field)
    end
    local numBonuses = tonumber(fields[13]) or 0
    return numBonuses
end
```

- [ ] **Step 7: Run tests — verify CountBonusIDs passes**

Run: `lua tests.lua`

- [ ] **Step 8: Write failing tests for `AssignVariantsToWinners`**

Insert before the summary block in `tests.lua`:

```lua

-- ===================== AssignVariantsToWinners =====================
print("\n=== AssignVariantsToWinners ===")

test("assigns best variant to highest-priority winner", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local bob = makePlayer("Bob", "guid-B", true)
    local winners = {
        makeRoll(alice, 90, "mainspec"),
        makeRoll(bob, 50, "mainspec"),
    }
    local variants = {
        { link = "plain-link", bonusCount = 3 },
        { link = "leech-link", bonusCount = 5 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "leech-link", "Alice gets best")
    assertEqual(winners[2].variantLink, "plain-link", "Bob gets plain")
end)

test("single winner gets best variant", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    local variants = {
        { link = "plain-link", bonusCount = 2 },
        { link = "socket-link", bonusCount = 4 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "socket-link", "gets best")
end)

test("empty variants sets no variantLink", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    Core.AssignVariantsToWinners(winners, {})
    assertNil(winners[1].variantLink)
end)

test("more winners than variants: extras get no variantLink", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local bob = makePlayer("Bob", "guid-B", true)
    local winners = {
        makeRoll(alice, 90, "mainspec"),
        makeRoll(bob, 50, "mainspec"),
    }
    local variants = {
        { link = "only-link", bonusCount = 3 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "only-link")
    assertNil(winners[2].variantLink)
end)

test("does not mutate variants array order", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    local variants = {
        { link = "plain", bonusCount = 2 },
        { link = "best", bonusCount = 5 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(variants[1].link, "plain", "original order preserved")
    assertEqual(variants[2].link, "best", "original order preserved")
end)
```

- [ ] **Step 9: Write failing tests for `FindVariantKey`**

Append before the summary block:

```lua

-- ===================== FindVariantKey =====================
print("\n=== FindVariantKey ===")

test("finds existing key with matching itemID", function()
    local items = {
        ["|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Helm]|r"] = { count = 1 },
    }
    local key = Core.FindVariantKey("12345", items)
    assertEqual(key, "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Helm]|r")
end)

test("returns nil when no match", function()
    local items = {
        ["|Hitem:99999:0:0:0:0:0:0:0:80:0:0:0:0|h[Other]|r"] = { count = 1 },
    }
    assertNil(Core.FindVariantKey("12345", items))
end)

test("returns nil for empty items table", function()
    assertNil(Core.FindVariantKey("12345", {}))
end)
```

- [ ] **Step 10: Implement `FindVariantKey` in Core.lua**

Add after `AssignVariantsToWinners`:

```lua
---Find the item key in an items table that shares the same base itemID.
---@param itemID string
---@param items table<string, table>
---@return string? existingKey
function Core.FindVariantKey(itemID, items)
    for key, _ in pairs(items) do
        if Core.ExtractItemID(key) == itemID then
            return key
        end
    end
    return nil
end
```

- [ ] **Step 11: Implement `AssignVariantsToWinners` in Core.lua**

Add after `CountBonusIDs`:

```lua
---Assign item variants to winners: best variant (most bonus IDs) to highest-priority winner.
---Modifies gewinner entries in-place by setting variantLink.
---@param gewinner roll[]
---@param variants itemVariant[]
function Core.AssignVariantsToWinners(gewinner, variants)
    local sorted = {}
    for i, v in ipairs(variants) do sorted[i] = v end
    table.sort(sorted, function(a, b) return a.bonusCount > b.bonusCount end)
    for i, winner in ipairs(gewinner) do
        if sorted[i] then
            winner.variantLink = sorted[i].link
        end
    end
end
```

- [ ] **Step 12: Run tests — verify all pass**

Run: `lua tests.lua`
Expected: All tests PASS including new ExtractItemID, CountBonusIDs, AssignVariantsToWinners, FindVariantKey suites

- [ ] **Step 13: Commit**

```bash
git add Core.lua tests.lua
git commit -m "feat: add ExtractItemID, CountBonusIDs, AssignVariantsToWinners, FindVariantKey to Core"
```

---

### Task 2: Type definitions in classes.lua

**Files:**
- Modify: `classes.lua`

- [ ] **Step 1: Add `itemVariant` class and update existing types**

After `---@class lootMasterPayload` block (end of file, line 97), add:

```lua

---@class itemVariant
---@field link string           -- Full item link for this specific variant
---@field bonusCount integer    -- Number of bonus IDs (higher = better)

---@class pendingTradeEntry
---@field groupKey string       -- key in currentId.items (for MarkAsTraded)
---@field variantLink string    -- specific item link (for FindItemInBags)
---@field winnerGuid string     -- winner's GUID (for MarkAsTraded)
```

Update existing `roll` class (line 4-7) to add `variantLink`:

```lua
---@class roll
---@field player player
---@field roll integer
---@field rollArt string
---@field variantLink string?   -- assigned variant link (nil for single-variant items)
```

Update `itemRoll` class (line 15-21) to add `variants`:

```lua
---@class itemRoll
---@field count integer
---@field rolls roll[]
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field isToken boolean
---@field bossName string?
---@field variants itemVariant[]?   -- variant links when grouped (nil for single items)
```

Update `syncWinnersPayload` (line 42-49) to add `variants`:

```lua
---@class syncWinnersPayload
---@field type "WINNERS"
---@field raidId string
---@field itemLink string
---@field count integer
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field bossName string?
---@field variants itemVariant[]?   -- variant data for grouped items
```

- [ ] **Step 2: Run tests to verify no breakage**

Run: `lua tests.lua`

- [ ] **Step 3: Commit**

```bash
git add classes.lua
git commit -m "feat: add itemVariant, variantLink, pendingTradeEntry type definitions"
```

---

### Task 3: Variant-aware item detection in Events.lua

**Files:**
- Modify: `Events.lua:116-142` (START_LOOT_ROLL handler)
- Modify: `Events.lua:57-82` (ErgebnisseAusgeben)
- Modify: `Events.lua:374-380` (/ola reroll)

- [ ] **Step 1: Update `START_LOOT_ROLL` for variant grouping**

`FindVariantKey` is now in Core.lua (added in Task 1). No local helper needed.

Replace the item tracking block in `START_LOOT_ROLL` (lines 128-137):

Old:
```lua
    -- Track in currentId.items as before
    if not self.currentId.items[itemLink] then
        self.currentId.items[itemLink] = { count = 1, gewinner = {}, rolls = {}, bossName = self.lastBossName }
        if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
        table.insert(self.currentId.dropOrder, itemLink)
        self:Print("Boss-Loot erkannt: " .. itemLink)
    else
        self.currentId.items[itemLink].count = self.currentId.items[itemLink].count + 1
        self:Print("Boss-Loot erkannt: " .. itemLink .. " x" .. self.currentId.items[itemLink].count)
    end
```

New:
```lua
    -- Track in currentId.items with variant grouping
    local itemID = Core.ExtractItemID(itemLink)
    local existingKey = itemID and Core.FindVariantKey(itemID, self.currentId.items)

    if existingKey and existingKey ~= itemLink then
        -- Variant of an existing item: group under the first-seen key
        local existing = self.currentId.items[existingKey]
        existing.count = existing.count + 1
        if not existing.variants then
            existing.variants = { { link = existingKey, bonusCount = Core.CountBonusIDs(existingKey) } }
        end
        table.insert(existing.variants, { link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) })
        self:Print("Boss-Loot Variante erkannt: " .. itemLink .. " (x" .. existing.count .. ")")
    elseif not self.currentId.items[itemLink] then
        self.currentId.items[itemLink] = {
            count = 1,
            gewinner = {},
            rolls = {},
            bossName = self.lastBossName,
            variants = { { link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) } },
        }
        if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
        table.insert(self.currentId.dropOrder, itemLink)
        self:Print("Boss-Loot erkannt: " .. itemLink)
    else
        -- Exact same link again
        local existing = self.currentId.items[itemLink]
        existing.count = existing.count + 1
        if existing.variants then
            table.insert(existing.variants, { link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) })
        end
        self:Print("Boss-Loot erkannt: " .. itemLink .. " x" .. existing.count)
    end
```

- [ ] **Step 2: Update `ErgebnisseAusgeben` for variant assignment**

In `ErgebnisseAusgeben` (line 57-82), after the `ErmittleGewinner` call (line 64) and before the `for` loop announcing winners (line 66), add variant assignment:

```lua
    local gewinner = Core.ErmittleGewinner(itemData.rolls, itemData.count, self.currentId.items, tokenFilter)

    -- Assign variants to winners (best variant to highest-priority winner)
    if itemData.variants and #itemData.variants > 1 then
        Core.AssignVariantsToWinners(gewinner, itemData.variants)
    end

    for _, win in pairs(gewinner) do
```

Update the winner announcement to show variant link when available. Replace line 67:

Old:
```lua
        local msg = win.rollArt .. ": " .. win.player.name .. " hat mit " .. win.roll .. " gewonnen!"
```

New:
```lua
        local displayLink = win.variantLink or self.currentItem
        local msg = win.rollArt .. ": " .. win.player.name .. " hat mit " .. win.roll .. " gewonnen! " .. displayLink
```

- [ ] **Step 3: Preserve `variants` in `/ola reroll`**

In the reroll handler (line 374-380), add `variants` to the fresh item table. Change:

```lua
        ObisLootAddon.currentId.items[ObisLootAddon.currentItem] = {
            count = origItem.count,
            gewinner = {},
            rolls = {},
            isToken = origItem.isToken,
            bossName = origItem.bossName,
        }
```

To:

```lua
        ObisLootAddon.currentId.items[ObisLootAddon.currentItem] = {
            count = origItem.count,
            gewinner = {},
            rolls = {},
            isToken = origItem.isToken,
            bossName = origItem.bossName,
            variants = origItem.variants,
        }
```

- [ ] **Step 4: Run tests**

Run: `lua tests.lua`

- [ ] **Step 5: Commit**

```bash
git add Events.lua
git commit -m "feat: variant-aware item grouping in START_LOOT_ROLL and ErgebnisseAusgeben"
```

---

### Task 4: Variant-aware loot pool in LootManager.lua

**Files:**
- Modify: `LootManager.lua:50-71` (AddToLootPool)

- [ ] **Step 1: Update `AddToLootPool` for variant grouping**

Replace `AddToLootPool` (lines 50-71):

```lua
---Add an item to the loot pool (or group with existing variant).
---@param itemLink string
---@param rollID integer
function ObisLootAddon:AddToLootPool(itemLink, rollID)
    local Core = ObisLootAddon.Core
    local itemID = Core.ExtractItemID(itemLink)

    -- Check for existing variant group in loot pool
    local existingKey = itemID and Core.FindVariantKey(itemID, self.lootPool)
    if existingKey == itemLink then existingKey = nil end

    if existingKey then
        -- Variant of existing pool entry: group under first-seen key
        table.insert(self.lootPool[existingKey].rollIDs, rollID)
        self.lootPool[existingKey].count = self.lootPool[existingKey].count + 1
    elseif not self.lootPool[itemLink] then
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
    else
        -- Exact same link: just add rollID and increment count
        table.insert(self.lootPool[itemLink].rollIDs, rollID)
        self.lootPool[itemLink].count = self.lootPool[itemLink].count + 1
    end
    -- Show/update popup
    self:UpdateLootPopup()
end
```

- [ ] **Step 2: Run tests**

Run: `lua tests.lua`

- [ ] **Step 3: Commit**

```bash
git add LootManager.lua
git commit -m "feat: variant-aware loot pool grouping in AddToLootPool"
```

---

### Task 5: Multi-item trade in TradeAssistant.lua

**Files:**
- Modify: `TradeAssistant.lua` (full rewrite of trade logic)

- [ ] **Step 1: Rewrite TradeAssistant.lua**

Replace the entire file content:

```lua
--- TradeAssistant.lua - Trade automation: range check, initiate trade, place items, track status.
--- Supports multi-item trades (up to 6 items per trade window).
--- Does NOT auto-accept trades (protected API).

local Core = ObisLootAddon.Core

---Resolve a player name to a raid unit token ("raid1", "raid2", etc.)
---@param name string
---@return string?
local function GetUnitTokenByName(name)
    for i = 1, 40 do
        local unitToken = "raid" .. i
        if Ambiguate(UnitName(unitToken) or "", "none") == name then return unitToken end
    end
    return nil
end

---Find an item in the player's bags by item link
---@param itemLink string
---@return integer? bag, integer? slot
function ObisLootAddon:FindItemInBags(itemLink)
    for bag = 0, 4 do
        local numSlots = C_Container.GetContainerNumSlots(bag)
        for slot = 1, numSlots do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.hyperlink == itemLink then
                return bag, slot
            end
        end
    end
    return nil, nil
end

---Check if a player is in trade range by name
---@param playerName string
---@return boolean
function ObisLootAddon:IsInTradeRange(playerName)
    local unit = GetUnitTokenByName(playerName)
    if not unit then return false end
    return CheckInteractDistance(unit, 2) and true or false
end

---Find all untraded items won by a specific player.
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

---Start trading with a winner: collect all untraded items, open trade window.
---@param winnerName string
---@param itemLink string  -- the specific item that triggered the trade (for context)
function ObisLootAddon:StartTrade(winnerName, itemLink)
    if not self:IsManager() then
        self:Print("Nur Manager können Trades starten.")
        return
    end

    local unit = GetUnitTokenByName(winnerName)
    if not unit then
        self:Print(winnerName .. " nicht im Raid gefunden!")
        return
    end

    if not CheckInteractDistance(unit, 2) then
        self:Print(winnerName .. " ist nicht in Reichweite!")
        return
    end

    -- Collect all untraded items for this winner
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

    -- If trade window already open with same person, just place items
    if TradeFrame and TradeFrame:IsShown() then
        local targetName = Ambiguate(GetUnitName("NPC", false) or "", "none")
        if targetName == winnerName then
            self:PlaceTradeItem()
            return
        else
            self:Print("Trade-Fenster ist mit " .. targetName .. " offen, nicht " .. winnerName)
            return
        end
    end

    InitiateTrade(unit)
end

---Place all pending trade items into sequential trade window slots.
function ObisLootAddon:PlaceTradeItem()
    if not self.pendingTrades then return end

    for i, entry in ipairs(self.pendingTrades.items) do
        if i > 6 then break end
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

---Mark an item as traded to a specific winner
---@param itemLink string  -- group key in currentId.items
---@param winnerGuid string
function ObisLootAddon:MarkAsTraded(itemLink, winnerGuid)
    local itemData = self.currentId.items[itemLink]
    if not itemData then return end

    if not itemData.traded then itemData.traded = {} end
    itemData.traded[winnerGuid] = date("%Y-%m-%d %H:%M")
    self:SaveId()
    self:BroadcastWinners(itemLink)
    self:Print("Handel abgeschlossen für " .. itemLink)
end

---Check if an item has been traded to a winner
---@param itemLink string
---@param winnerGuid string
---@return boolean
function ObisLootAddon:IsTraded(itemLink, winnerGuid)
    local itemData = self.currentId.items[itemLink]
    if not itemData or not itemData.traded then return false end
    return itemData.traded[winnerGuid] ~= nil
end

-- Trade events
function ObisLootAddon:TRADE_SHOW()
    self:PlaceTradeItem()
end

---Track successful trade completion via system message.
---Marks ALL items in pendingTrades as traded.
function ObisLootAddon:UI_INFO_MESSAGE(_, _, msg)
    ---@diagnostic disable-next-line: undefined-global
    if msg == ERR_TRADE_COMPLETE and self.pendingTrades then
        for _, entry in ipairs(self.pendingTrades.items) do
            self:MarkAsTraded(entry.groupKey, entry.winnerGuid)
        end
    end
end

function ObisLootAddon:TRADE_CLOSED()
    self.pendingTrades = nil
end
```

- [ ] **Step 2: Run tests**

Run: `lua tests.lua`

- [ ] **Step 3: Commit**

```bash
git add TradeAssistant.lua
git commit -m "feat: multi-item trade with GetUntradedItemsForWinner"
```

---

### Task 6: Sync variant data

**Files:**
- Modify: `Sync.lua:13-31` (BroadcastWinners)
- Modify: `Sync.lua:179-201` (HandleWinnersSync)

- [ ] **Step 1: Add `variants` to `BroadcastWinners` payload**

In `BroadcastWinners` (line 21-30), add `variants` to the payload table:

```lua
    local payload = {
        type = "WINNERS",
        raidId = self.currentId.raidId,
        itemLink = itemLink,
        count = itemData.count,
        gewinner = itemData.gewinner,
        traded = itemData.traded,
        bossName = itemData.bossName,
        variants = itemData.variants,
    }
```

- [ ] **Step 2: Update `HandleWinnersSync` to merge variants**

In `HandleWinnersSync` (lines 179-201), update BOTH branches:

**Item-not-yet-known branch** (lines 186-192) — add `variants`:

```lua
        self.currentId.items[payload.itemLink] = {
            count = payload.count or #payload.gewinner,
            rolls = {},
            gewinner = payload.gewinner,
            traded = payload.traded,
            bossName = payload.bossName,
            variants = payload.variants,
        }
```

**Item-exists branch** (lines 196-197) — merge variants:

```lua
        itemData.gewinner = payload.gewinner
        itemData.traded = payload.traded
        if payload.variants then
            itemData.variants = payload.variants
        end
```

- [ ] **Step 3: Run tests**

Run: `lua tests.lua`

- [ ] **Step 4: Commit**

```bash
git add Sync.lua
git commit -m "feat: sync variant data in BroadcastWinners/HandleWinnersSync"
```

---

### Task 7: Show variant links in BossLootPanel.lua

**Files:**
- Modify: `BossLootPanel.lua` (CreateResolvedRow function, around line 449)

- [ ] **Step 1: Use `variantLink` for item display in resolved rows**

In `CreateResolvedRow` (around line 449), the function receives `itemLink` and `winner` parameters. When `winner.variantLink` exists and differs from `itemLink`, show the variant link instead so the tooltip shows the correct tertiary/socket info.

Find the item label creation (around line 454-456):

```lua
    local extraText = copyLabel or ""
    local itemLabel = CreateItemLabel(group, itemLink, extraText)
```

Replace with:

```lua
    local displayLink = winner.variantLink or itemLink
    local extraText = copyLabel or ""
    if winner.variantLink and winner.variantLink ~= itemLink then
        extraText = extraText .. " *"
    end
    local itemLabel = CreateItemLabel(group, displayLink, extraText)
```

This shows the variant's actual link (so hovering shows the correct tooltip with tertiary/socket info), and adds a `*` indicator when it's a different variant from the group key.

- [ ] **Step 2: Run tests**

Run: `lua tests.lua`

- [ ] **Step 3: Commit**

```bash
git add BossLootPanel.lua
git commit -m "feat: show variant-specific item links in resolved rows"
```

---

## Implementation Order

```
Task 1 (Core functions + tests)     ← foundation, TDD
  ↓
Task 2 (classes.lua types)           ← type definitions
  ↓
Task 3 (Events.lua variant grouping) ← detection + winner assignment
  ↓
Task 4 (LootManager.lua pool)       ← loot pool grouping
  ↓
Task 5 (TradeAssistant.lua rewrite)  ← multi-item trade
  ↓
Task 6 (Sync.lua)                    ← variant data propagation
  ↓
Task 7 (BossLootPanel.lua)           ← UI display
```

All tasks are sequential — each builds on the previous. Task 1 must come first (Core functions used everywhere). Tasks 3-4 can theoretically be swapped but sequential is safer.
