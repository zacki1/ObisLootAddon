# Loot UX Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add drop-order display with boss headings, rollArt editing, error-safe item retention, and manual winner assignment.

**Architecture:** Extend the existing `currentId` with a `dropOrder` array and per-item `bossName`. Display code iterates `dropOrder` for ordering; roll logic stays untouched. New UI dropdowns follow existing `ChangeWinner`/`AceGUI` patterns.

**Tech Stack:** Lua 5.4, Ace3 (AceGUI, AceComm, AceEvent), WoW Interface 120000

**Spec:** `docs/superpowers/specs/2026-03-28-loot-ux-improvements-design.md`

---

### Task 1: Update Data Model (classes.lua)

**Files:**
- Modify: `classes.lua:15-20` (itemRoll class)
- Modify: `classes.lua:25-30` (id class)
- Modify: `classes.lua:40-46` (syncWinnersPayload class)
- Modify: `classes.lua:48-51` (syncFullPayload class)

- [ ] **Step 1: Add bossName to itemRoll class**

```lua
---@class itemRoll
---@field count integer
---@field rolls roll[]
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field isToken boolean
---@field bossName string?          -- encounter name from ENCOUNTER_END
```

- [ ] **Step 2: Add dropOrder to id class**

```lua
---@class id
---@field id integer
---@field raidId string?  -- Weekly reset ID (e.g. "W-2026-03-18")
---@field items itemDict
---@field rerollArchive itemDict
---@field roster roster
---@field dropOrder string[]?       -- itemLinks in detection order
```

- [ ] **Step 3: Add bossName to syncWinnersPayload**

```lua
---@class syncWinnersPayload
---@field type "WINNERS"
---@field raidId string
---@field itemLink string
---@field count integer
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field bossName string?           -- NEW: boss name for item creation on receiver
```

- [ ] **Step 4: Add dropOrder to syncFullPayload**

```lua
---@class syncFullPayload
---@field type "FULL_SYNC"
---@field raidId string
---@field items itemDict
---@field dropOrder string[]?        -- NEW: item display order
```

- [ ] **Step 5: Commit**

```bash
git add classes.lua
git commit -m "feat: add bossName and dropOrder to data model"
```

---

### Task 2: Initialize dropOrder in all currentId creation points

**Files:**
- Modify: `ObisLoot.lua:12-17` (default currentId)
- Modify: `Events.lua:188-195` (CheckAndUpdateWeeklyId)
- Modify: `Events.lua:354-362` (/ola reset)
- Modify: `DebugMode.lua:98-107` (debug setup)

- [ ] **Step 1: Add dropOrder to default currentId in ObisLoot.lua**

At `ObisLoot.lua:12-17`, add `dropOrder = {}`:

```lua
ObisLootAddon.currentId = {
    id = 0,
    items = {},
    rerollArchive = {},
    roster = {},
    dropOrder = {},
}
```

- [ ] **Step 2: Add dropOrder to CheckAndUpdateWeeklyId in Events.lua**

At `Events.lua:188-195`, add `dropOrder = {}`:

```lua
ObisLootAddon.currentId = {
    id = 0,
    raidId = weeklyId,
    items = {},
    rerollArchive = {},
    roster = {},
    dropOrder = {},
}
```

- [ ] **Step 3: Add dropOrder to /ola reset in Events.lua**

At `Events.lua:354-362`, add `dropOrder = {}`:

```lua
ObisLootAddon.currentId = {
    id = 0,
    items = {},
    rerollArchive = {},
    roster = {},
    dropOrder = {},
}
```

- [ ] **Step 4: Add dropOrder to DebugMode.lua**

At `DebugMode.lua`, where `self.currentId.items[itemLink]` is set, also append to dropOrder. Before the item assignment, add:

```lua
if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
table.insert(self.currentId.dropOrder, itemLink)
```

- [ ] **Step 5: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed) (no test changes needed — these are init-only changes)

- [ ] **Step 6: Commit**

```bash
git add ObisLoot.lua Events.lua DebugMode.lua
git commit -m "feat: initialize dropOrder in all currentId creation points"
```

---

### Task 3: Register ENCOUNTER_END and track lastBossName

**Files:**
- Modify: `ObisLoot.lua:81-89` (register event)
- Modify: `Events.lua` (add handler, reset on zone change)

- [ ] **Step 1: Register ENCOUNTER_END event in ObisLoot.lua**

At `ObisLoot.lua`, after the existing `RegisterEvent` calls, add:

```lua
self:RegisterEvent("ENCOUNTER_END")
```

- [ ] **Step 2: Add ENCOUNTER_END handler in Events.lua**

Add after the `ZONE_CHANGED_NEW_AREA` handler:

```lua
function ObisLootAddon:ENCOUNTER_END(_, encounterID, encounterName, difficultyID, groupSize, success)
    if success == 1 then
        self.lastBossName = encounterName
    end
end
```

- [ ] **Step 3: Reset lastBossName on zone change**

In the existing `ZONE_CHANGED_NEW_AREA` handler (`Events.lua:265-268`), add reset before the existing logic:

```lua
function ObisLootAddon:ZONE_CHANGED_NEW_AREA()
    self.lastBossName = nil
    if not IsInRaid() then return end
    CheckAndUpdateWeeklyId()
end
```

- [ ] **Step 4: Commit**

```bash
git add ObisLoot.lua Events.lua
git commit -m "feat: track boss name from ENCOUNTER_END event"
```

---

### Task 4: Append to dropOrder and tag bossName at item insertion points

**Files:**
- Modify: `Events.lua:118-119` (START_LOOT_ROLL)
- Modify: `Events.lua:93-95` (CHAT_MSG_RAID recording)
- Modify: `Events.lua:324-338` (/ola post)
- Modify: `LootManager.lua:124-127` (StartLootRoll defensive)
- Modify: `Sync.lua:184-189` (HandleWinnersSync)

- [ ] **Step 1: Tag bossName and append dropOrder in START_LOOT_ROLL**

At `Events.lua:118-119`, change:

```lua
if not self.currentId.items[itemLink] then
    self.currentId.items[itemLink] = { count = 1, gewinner = {}, rolls = {}, bossName = self.lastBossName }
    if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
    table.insert(self.currentId.dropOrder, itemLink)
    self:Print("Boss-Loot erkannt: " .. itemLink)
```

- [ ] **Step 2: Tag bossName and append dropOrder in CHAT_MSG_RAID recording**

At `Events.lua:93-95`, change:

```lua
if not self.currentId.items[itemLink] then
    self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {}, bossName = self.lastBossName }
    if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
    table.insert(self.currentId.dropOrder, itemLink)
end
```

- [ ] **Step 3: Clear lastBossName and append dropOrder in /ola post**

At `Events.lua:324-338`, before `ObisLootAddon:StartLootRoll(item)`, clear the boss name so manually posted items don't inherit stale names:

```lua
if cmd == "post" and item then
    count = tonumber(count) or 1
    ObisLootAddon.lastBossName = nil  -- manual posts have no boss
    -- Add to loot pool if not already there ...
```

- [ ] **Step 4: Tag bossName and append dropOrder in LootManager.StartLootRoll**

At `LootManager.lua:124-127`, change the defensive creation:

```lua
if not self.currentId.items[itemLink] then
    local isToken = self.lootPool[itemLink].isToken or false
    self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {}, isToken = isToken, bossName = self.lastBossName }
    if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
    table.insert(self.currentId.dropOrder, itemLink)
end
```

- [ ] **Step 5: Append dropOrder and set bossName in HandleWinnersSync**

At `Sync.lua:184-189`, when creating a new item from a winner broadcast, include bossName and append to dropOrder:

```lua
if not itemData then
    self.currentId.items[payload.itemLink] = {
        count = payload.count or #payload.gewinner,
        rolls = {},
        gewinner = payload.gewinner,
        traded = payload.traded,
        bossName = payload.bossName,
    }
    if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
    table.insert(self.currentId.dropOrder, payload.itemLink)
```

- [ ] **Step 6: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 7: Commit**

```bash
git add Events.lua LootManager.lua Sync.lua
git commit -m "feat: track dropOrder and bossName at all item insertion points"
```

---

### Task 5: Include dropOrder and bossName in sync protocol

**Files:**
- Modify: `Sync.lua:21-29` (BroadcastWinners payload)
- Modify: `Sync.lua:39-43` (BroadcastFullSync payload)
- Modify: `Sync.lua:206-214` (HandleFullSync receiver)

- [ ] **Step 1: Add bossName to BroadcastWinners payload**

At `Sync.lua:21-29`, add `bossName` to the WINNERS payload:

```lua
local payload = {
    type = "WINNERS",
    raidId = self.currentId.raidId,
    itemLink = itemLink,
    count = itemData.count,
    gewinner = itemData.gewinner,
    traded = itemData.traded,
    bossName = itemData.bossName,
}
```

- [ ] **Step 2: Add dropOrder to BroadcastFullSync payload**

At `Sync.lua:39-43`, add `dropOrder`:

```lua
local payload = {
    type = "FULL_SYNC",
    raidId = self.currentId.raidId,
    items = self.currentId.items,
    dropOrder = self.currentId.dropOrder,
}
```

- [ ] **Step 3: Store dropOrder in HandleFullSync**

At `Sync.lua:206-214`, after the items merge loop, add:

```lua
if payload.dropOrder then
    self.currentId.dropOrder = payload.dropOrder
end
```

- [ ] **Step 4: Commit**

```bash
git add Sync.lua
git commit -m "feat: sync dropOrder and bossName in sync protocol"
```

---

### Task 6: Display items in drop order with boss headings (main window)

**Files:**
- Modify: `gui.lua:18-30` (AddItemsToScroll)
- Modify: `gui.lua:46-73` (CreateAllRaidsList)

- [ ] **Step 1: Rewrite AddItemsToScroll to use dropOrder with boss headings**

Replace `gui.lua:18-30`:

```lua
---Add items from a single id to a scroll container, in drop order with boss headings
---@param scroll AceGUIScrollFrame
---@param id id
---@param isCurrent boolean
local function AddItemsToScroll(scroll, id, isCurrent)
    local lastBoss = false  -- use false to distinguish "not set" from nil
    local itemOrder = id.dropOrder and #id.dropOrder > 0 and id.dropOrder

    local function addItem(itemLink, data)
        if type(itemLink) ~= "string" then
            id.items[itemLink] = nil
            return
        end
        -- Boss heading
        local boss = data.bossName
        if boss ~= lastBoss and lastBoss ~= false then
            -- Transition: insert heading or separator
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss or "")
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        elseif boss and lastBoss == false then
            -- First item with a boss name
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss)
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        end
        lastBoss = boss

        if #data.gewinner > 0 then
            for _, winner in pairs(data.gewinner) do
                scroll:AddChild(ObisLootAddon:CreateItemListItem(itemLink, winner, isCurrent))
            end
        else
            scroll:AddChild(ObisLootAddon:CreateUnresolvedItem(itemLink, data, isCurrent))
        end
    end

    if itemOrder then
        for _, itemLink in ipairs(itemOrder) do
            local data = id.items[itemLink]
            if data then addItem(itemLink, data) end
        end
    else
        -- Legacy fallback: no dropOrder
        for itemLink, data in pairs(id.items) do
            addItem(itemLink, data)
        end
    end
end
```

- [ ] **Step 2: Update CreateAllRaidsList to pass isCurrent**

At `gui.lua:46-73`, update the two `AddItemsToScroll` calls:

```lua
-- Current raid first
if self.currentId.raidId and next(self.currentId.items) then
    ...
    AddItemsToScroll(scroll, self.currentId, true)
end

-- Past raids
for raidId, id in pairs(ObisLootCharDB.History or {}) do
    if raidId ~= (self.currentId.raidId or "") and next(id.items) then
        ...
        AddItemsToScroll(scroll, id, false)
    end
end
```

- [ ] **Step 3: Update CreateItemList to pass isCurrent**

At `gui.lua:35-42` (`CreateItemList`), add `isCurrent` parameter:

```lua
function ObisLootAddon:CreateItemList(id, isCurrent)
    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)
    AddItemsToScroll(scroll, id, isCurrent or false)
    return scroll
end
```

- [ ] **Step 4: Update ToggleMainFrame dropdown callback to pass isCurrent**

In the `historyDropdown` `OnValueChanged` callback, pass whether the selected id is current:

```lua
historyDropdown:SetCallback("OnValueChanged", function(_, _, raidId)
    contentArea:ReleaseChildren()
    if raidId == "__ALL__" then
        contentArea:AddChild(self:CreateAllRaidsList())
    else
        local id = ObisLootCharDB.History[raidId] or self.currentId
        local isCurrent = (id == self.currentId)
        contentArea:AddChild(self:CreateItemList(id, isCurrent))
    end
end)
```

- [ ] **Step 5: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 6: Commit**

```bash
git add gui.lua
git commit -m "feat: display items in drop order with boss headings"
```

---

### Task 7: Display items in drop order in LootPopup

**Files:**
- Modify: `LootPopup.lua:244-251` (UpdateLootPopup loop)

- [ ] **Step 1: Replace pairs(lootPool) with dropOrder iteration**

Replace `LootPopup.lua:244-251`:

```lua
    local itemOrder = self.currentId.dropOrder and #self.currentId.dropOrder > 0 and self.currentId.dropOrder
    local lastBoss = false

    local function addPoolItem(itemLink)
        local poolEntry = self.lootPool[itemLink]
        if not poolEntry then return end

        -- Boss heading
        local itemData = self.currentId.items[itemLink]
        local boss = itemData and itemData.bossName
        if boss ~= lastBoss and lastBoss ~= false then
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss or "")
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        elseif boss and lastBoss == false then
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss)
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        end
        lastBoss = boss

        scroll:AddChild(CreateItemRow(itemLink, poolEntry))
    end

    if itemOrder then
        for _, itemLink in ipairs(itemOrder) do
            addPoolItem(itemLink)
        end
    else
        for itemLink, _ in pairs(self.lootPool) do
            addPoolItem(itemLink)
        end
    end
```

- [ ] **Step 2: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 3: Commit**

```bash
git add LootPopup.lua
git commit -m "feat: display loot popup items in drop order with boss headings"
```

---

### Task 8: Add rollArt dropdown to main view (resolved items)

**Files:**
- Modify: `gui.lua:91-195` (CreateItemListItem)
- Modify: `gui.lua:18-30` (AddItemsToScroll — pass isCurrent to CreateItemListItem)

- [ ] **Step 1: Add ChangeRollArt callback**

After the existing `ChangeWinner` function (`gui.lua:75-85`), add:

```lua
local ROLL_ART_LIST = { "mainspec", "offspec", "transmog" }
local ROLL_ART_LABELS = { "MS", "OS", "TMog" }

local function ChangeRollArt(widget, event, index)
    local item = widget:GetUserData("item")
    local gewinner = widget:GetUserData("winner")
    for _, winner in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
        if winner.player.guid == gewinner.player.guid then
            winner.rollArt = ROLL_ART_LIST[index]
        end
    end
    ObisLootAddon:SaveId()
    ObisLootAddon:BroadcastWinners(item)
end
```

- [ ] **Step 2: Add isCurrent parameter and update widget widths**

Add `isCurrent` parameter to `CreateItemListItem`:

```lua
function ObisLootAddon:CreateItemListItem(itemLink, gewinner, isCurrent)
```

Change the relative widths for existing widgets:

- `itemText:SetRelativeWidth(0.24)` (was 0.33)
- `playerText` (winner dropdown): add `playerText:SetRelativeWidth(0.24)`
- `button` ("Rolls ausgeben"): add `button:SetRelativeWidth(0.14)`

Update the disabled check for winner dropdown to also check `isCurrent`:

```lua
if not ObisLootAddon:IsManager() or not isCurrent then
    playerText:SetDisabled(true)
end
```

- [ ] **Step 3: Add rollArt dropdown widget after winner dropdown**

After the `playerText` setup and before the button, add:

```lua
local rollArtDropdown = AceGUI:Create("Dropdown")--[[@as AceGUIDropdown]]
rollArtDropdown:SetLabel("Typ:")
rollArtDropdown:SetRelativeWidth(0.14)
rollArtDropdown:SetUserData("item", itemLink)
rollArtDropdown:SetUserData("winner", gewinner)
rollArtDropdown:SetList(ROLL_ART_LABELS)
-- Set current value
for i, art in ipairs(ROLL_ART_LIST) do
    if art == gewinner.rollArt then
        rollArtDropdown:SetValue(i)
        break
    end
end
rollArtDropdown:SetCallback("OnValueChanged", ChangeRollArt)
if not ObisLootAddon:IsManager() or not isCurrent then
    rollArtDropdown:SetDisabled(true)
end
```

Add it as a child between `playerText` and `button`:

```lua
group:AddChild(itemText)
group:AddChild(playerText)
group:AddChild(rollArtDropdown)
group:AddChild(button)
```

- [ ] **Step 4: Update trade controls width**

Change trade button and traded label relative width to `0.20`:
- `tradedLabel:SetRelativeWidth(0.20)` (was 0.33)
- `tradeButton:SetRelativeWidth(0.20)` (was 0.33)

- [ ] **Step 5: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 6: Commit**

```bash
git add gui.lua
git commit -m "feat: add rollArt dropdown to main view for changing winner roll type"
```

---

### Task 9: Don't remove items on error + preserve fields on reroll

**Files:**
- Modify: `Events.lua:69-71` (ErgebnisseAusgeben error path)
- Modify: `Events.lua:346-352` (/ola reroll)

- [ ] **Step 1: Remove item deletion on error**

At `Events.lua:69-71`, replace:

```lua
else
    SendChatMessage("Fehler beim ermitteln der Gewinner", "RAID")
    if self.currentItem then
        self.currentId.items[self.currentItem] = nil
    end
```

With:

```lua
else
    SendChatMessage("Fehler beim ermitteln der Gewinner", "RAID")
    -- Item stays with empty gewinner and rolls intact for reroll or manual assignment
```

- [ ] **Step 2: Preserve bossName and isToken on reroll**

At `Events.lua:346-352`, change the reroll reset to preserve fields:

```lua
elseif cmd == "reroll" then
    SendChatMessage("Reroll für: " .. ObisLootAddon.currentItem, "RAID")
    local origItem = ObisLootAddon.currentId.items[ObisLootAddon.currentItem]
    ObisLootAddon.rerollArchive[ObisLootAddon.currentItem] = origItem
    ObisLootAddon.currentId.items[ObisLootAddon.currentItem] = {
        count = origItem.count,
        gewinner = {},
        rolls = {},
        isToken = origItem.isToken,
        bossName = origItem.bossName,
    }
    IsReroll = true
    ObisLootAddon:RegisterEvent("CHAT_MSG_SYSTEM")
```

- [ ] **Step 3: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 4: Commit**

```bash
git add Events.lua
git commit -m "fix: keep items on error, preserve bossName/isToken on reroll"
```

---

### Task 10: Manual winner assignment on unresolved items

**Files:**
- Modify: `gui.lua:202-255` (CreateUnresolvedItem)

- [ ] **Step 1: Add isCurrent parameter to CreateUnresolvedItem**

Change the function signature:

```lua
function ObisLootAddon:CreateUnresolvedItem(itemLink, data, isCurrent)
```

- [ ] **Step 2: Add player dropdown and rollArt dropdown for manual assignment**

After the existing item label and before the manager controls, add (inside the `if ObisLootAddon:IsManager()` block, only when `isCurrent`):

```lua
if ObisLootAddon:IsManager() and isCurrent then
    -- Manual assignment controls
    local names = ObisLootAddon:GetMemberNamesOfCurrentId()

    local manualRollArt = AceGUI:Create("Dropdown")--[[@as AceGUIDropdown]]
    manualRollArt:SetLabel("Typ:")
    manualRollArt:SetRelativeWidth(0.12)
    manualRollArt:SetList({ "MS", "OS", "TMog" })
    manualRollArt:SetValue(1)  -- default mainspec
    group:AddChild(manualRollArt)

    local manualPlayer = AceGUI:Create("Dropdown")--[[@as AceGUIDropdown]]
    manualPlayer:SetLabel("Gewinner:")
    manualPlayer:SetRelativeWidth(0.20)
    manualPlayer:SetList(names)
    manualPlayer:SetCallback("OnValueChanged", function(widget, event, index)
        local selectedName = widget.list[index]
        local player = ObisLootAddon:GetPlayer(selectedName)
        if not player then return end

        -- Prevent duplicate assignment
        for _, w in ipairs(data.gewinner) do
            if w.player.guid == player.guid then
                ObisLootAddon:Print("Spieler bereits zugewiesen.")
                return
            end
        end

        local rollArts = { "mainspec", "offspec", "transmog" }
        local artIndex = manualRollArt:GetValue() or 1
        table.insert(data.gewinner, {
            player = player,
            roll = 0,
            rollArt = rollArts[artIndex],
        })
        ObisLootAddon:SaveId()
        ObisLootAddon:BroadcastWinners(itemLink)
        ObisLootAddon:ToggleMainFrame()
        ObisLootAddon:ToggleMainFrame()
    end)
    group:AddChild(manualPlayer)

    -- Roll starten button
    local isRolling = self.currentItem == itemLink
    if isRolling then
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        label:SetText("|cffffcc00Würfeln läuft...|r")
        label:SetRelativeWidth(0.18)
        group:AddChild(label)
    else
        local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
        rollBtn:SetText("Roll starten")
        rollBtn:SetRelativeWidth(0.18)
        rollBtn:SetCallback("OnClick", function()
            self.currentItem = itemLink
            self.currentId.items[itemLink].rolls = {}
            SendChatMessage("Gewürfelt wird für: " .. itemLink, "RAID")
            self:UpdateRollDisplay()
            self:RegisterEvent("CHAT_MSG_SYSTEM")
        end)
        group:AddChild(rollBtn)
    end
else
    -- Non-manager or historical: just show status
    local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
    if self.currentItem == itemLink then
        label:SetText("|cffffcc00Würfeln läuft...|r")
    else
        label:SetText("Warte auf Roll...")
    end
    label:SetRelativeWidth(0.5)
    group:AddChild(label)
end
```

This replaces the existing manager/non-manager block (lines 223-252).

- [ ] **Step 3: Run tests**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 4: Commit**

```bash
git add gui.lua
git commit -m "feat: allow manual winner assignment on unresolved items"
```

---

### Task 11: Final verification

- [ ] **Step 1: Run full test suite**

Run: `lua tests.lua`
Expected: All tests PASS (0 failed)

- [ ] **Step 2: Verify no stale ObisLootAddonDB references for per-char data**

Run: `grep -rn "ObisLootAddonDB\.\(Ids\|History\|isLootMaster\|tokenHandling\)" *.lua`
Expected: Only migration code in ObisLoot.lua

- [ ] **Step 3: Verify all features touched correct files**

Checklist:
- [ ] `classes.lua` has `bossName` and `dropOrder` fields
- [ ] All `currentId` creation points have `dropOrder = {}`
- [ ] `ENCOUNTER_END` registered and handled
- [ ] `lastBossName` cleared on zone change and `/ola post`
- [ ] All item insertion points append to `dropOrder` and set `bossName`
- [ ] `FULL_SYNC` includes and receives `dropOrder`
- [ ] `WINNERS` payload includes `bossName`
- [ ] `HandleWinnersSync` appends to `dropOrder` and sets `bossName`
- [ ] Both display views iterate `dropOrder` with boss headings
- [ ] `ChangeRollArt` callback and dropdown added
- [ ] Winner and rollArt dropdowns disabled for historical items (`isCurrent`)
- [ ] Error path no longer deletes items
- [ ] Reroll preserves `bossName` and `isToken`
- [ ] Manual assignment with duplicate-GUID check
- [ ] `isCurrent` propagated through `AddItemsToScroll`
