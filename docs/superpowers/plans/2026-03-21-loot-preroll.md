# Loot Pre-Roll & Auto-Pass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Auto-collect boss loot for the loot master, let raid members pre-select roll preferences (MS/OS/TMog/Pass) synced across clients, and auto-execute rolls when the loot master starts rolling.

**Architecture:** Two new files — `LootManager.lua` (loot detection, classification, auto-pass, pre-selection state, auto-roll) and `LootPopup.lua` (popup UI with expandable items). Sync.lua gets three new message types: `PRE_ROLL`, `ROLL_START`, `PRE_ROLL_SYNC`. Events.lua delegates `START_LOOT_ROLL` to LootManager and hooks `/ola post` for auto-roll triggering.

**Tech Stack:** AceGUI-3.0 (UI), AceComm-3.0 / AceSerializer-3.0 (sync), WoW Loot API (`GetLootRollItemInfo`, `RollOnLoot`, `RandomRoll`)

**Spec:** `docs/superpowers/specs/2026-03-21-loot-preroll-design.md`

---

## File Structure

| File | Action | Responsibility |
|------|--------|---------------|
| `classes.lua` | Modify | Add `lootPoolEntry`, `preRollPayload`, `rollStartPayload`, `preRollSyncPayload` types |
| `ObisLoot.lua` | Modify | Init `lootPool` table, init `isLootMaster` setting |
| `LootManager.lua` | Create | Loot detection, item classification (BoP + Epic+), auto-pass/transmog, pre-selection state, auto-roll execution |
| `Sync.lua` | Modify | Add `PRE_ROLL`, `ROLL_START`, `PRE_ROLL_SYNC` handlers + sender validation |
| `Events.lua` | Modify | Delegate `START_LOOT_ROLL` to LootManager; add `/ola lootmaster`, `/ola loot` commands; hook `/ola post` and `/ola stop` for loot pool integration |
| `LootPopup.lua` | Create | Popup UI: expandable item rows, MS/OS/TMog/Pass buttons, "Roll starten" button, pre-selection list |
| `ObisLootAddon.toc` | Modify | Add `LootManager.lua` and `LootPopup.lua` to load order |

---

### Task 1: Add type annotations for loot pool and sync payloads

**Files:**
- Modify: `classes.lua`

- [ ] **Step 1: Add loot pool and sync type definitions**

At the end of `classes.lua`, append:

```lua

---@class lootPoolEntry
---@field rollIDs integer[]
---@field count integer
---@field preSelections {[string]: string}

---@class lootPool: {[string]: lootPoolEntry}

---@class preRollPayload
---@field type "PRE_ROLL"
---@field raidId string
---@field itemLink string
---@field playerGuid string
---@field playerName string
---@field selection string

---@class rollStartPayload
---@field type "ROLL_START"
---@field raidId string
---@field itemLink string

---@class preRollSyncPayload
---@field type "PRE_ROLL_SYNC"
---@field raidId string
---@field lootPool {[string]: {preSelections: {[string]: string}}}
```

- [ ] **Step 2: Commit**

```bash
git add classes.lua
git commit -m "feat: add type annotations for loot pool and pre-roll sync"
```

---

### Task 2: Init loot pool state and isLootMaster setting

**Files:**
- Modify: `ObisLoot.lua:10-17` (addon state)
- Modify: `ObisLoot.lua:41-57` (OnInitialize)

- [ ] **Step 1: Add lootPool state**

In `ObisLoot.lua`, after line 23 (`ObisLootAddon.rerollArchive = {}`), add:

```lua

-- Loot pool: pre-roll selections per detected item (ephemeral, not persisted)
---@type lootPool
ObisLootAddon.lootPool = {}
```

- [ ] **Step 2: Init isLootMaster setting in OnInitialize**

In `ObisLoot.lua`, inside `OnInitialize()`, after the `ObisLootAddonDB.History` init line (line 45), add:

```lua
    if ObisLootAddonDB.isLootMaster == nil then ObisLootAddonDB.isLootMaster = false end
```

- [ ] **Step 3: Commit**

```bash
git add ObisLoot.lua
git commit -m "feat: init lootPool state and isLootMaster setting"
```

---

### Task 3: Create LootManager.lua — item classification and auto-action

**Files:**
- Create: `LootManager.lua`

- [ ] **Step 1: Create LootManager.lua**

Create `LootManager.lua` with the following content:

```lua
--- LootManager.lua - Loot detection, item classification, auto-pass/collect,
--- pre-selection state, and auto-roll execution.

local Core = ObisLootAddon.Core

---Classify an item from START_LOOT_ROLL.
---Equipment/Token = BoP + Epic+ quality. Everything else = cosmetic.
---@param rollID integer
---@return boolean isEquipment, string? itemLink, boolean canDisenchant
function ObisLootAddon:ClassifyLootItem(rollID)
    local _, _, _, quality, bindOnPickup, _, _, canDisenchant, _, _, _, _, _, _, itemLink = GetLootRollItemInfo(rollID)
    if not itemLink then return false, nil, false end
    if not Core.IsLootRelevant(quality, 4) then return false, nil, false end
    if not bindOnPickup then return false, itemLink, canDisenchant end
    return true, itemLink, canDisenchant
end

---Handle a detected loot roll: classify, auto-act, and add to loot pool.
---Called from START_LOOT_ROLL event handler.
---@param rollID integer
function ObisLootAddon:HandleLootRoll(rollID)
    local isEquipment, itemLink, canDisenchant = self:ClassifyLootItem(rollID)
    if not itemLink then return end

    -- Non-equipment items: do nothing, let players use WoW roll UI
    if not isEquipment then return end

    -- Auto-action for equipment/token items
    if ObisLootAddonDB.isLootMaster then
        -- Loot master: auto-roll transmog (lowest priority) to collect
        if canDisenchant then
            RollOnLoot(rollID, LOOT_ROLL_TYPE_DISENCHANT)
        else
            RollOnLoot(rollID, LOOT_ROLL_TYPE_GREED)
        end
    else
        -- Everyone else: auto-pass
        RollOnLoot(rollID, LOOT_ROLL_TYPE_PASS)
    end

    -- Add to loot pool for pre-selection
    self:AddToLootPool(itemLink, rollID)
end

---Add an item to the loot pool (or increment count if duplicate).
---@param itemLink string
---@param rollID integer
function ObisLootAddon:AddToLootPool(itemLink, rollID)
    if not self.lootPool[itemLink] then
        self.lootPool[itemLink] = {
            rollIDs = { rollID },
            count = 1,
            preSelections = {},
        }
    else
        table.insert(self.lootPool[itemLink].rollIDs, rollID)
        self.lootPool[itemLink].count = self.lootPool[itemLink].count + 1
    end
    -- Show/update popup
    self:UpdateLootPopup()
end

---Remove an item from the loot pool (called after roll is completed).
---@param itemLink string
function ObisLootAddon:RemoveFromLootPool(itemLink)
    self.lootPool[itemLink] = nil
    self:UpdateLootPopup()
end

---Set a pre-selection for the local player and broadcast it.
---@param itemLink string
---@param selection string "mainspec"|"offspec"|"transmog"|"pass"
function ObisLootAddon:SetPreSelection(itemLink, selection)
    if not self.lootPool[itemLink] then return end

    local myGuid = UnitGUID("player")
    self.lootPool[itemLink].preSelections[myGuid] = selection

    -- Broadcast to raid
    self:BroadcastPreRoll(itemLink, myGuid, UnitName("player"), selection)

    -- Update popup
    self:UpdateLootPopup()
end

---Execute auto-roll for the local player based on their pre-selection.
---Called when ROLL_START is received or when loot master starts a roll locally.
---@param itemLink string
function ObisLootAddon:ExecuteAutoRoll(itemLink)
    local poolEntry = self.lootPool[itemLink]
    if not poolEntry then return end

    local myGuid = UnitGUID("player")
    local selection = poolEntry.preSelections[myGuid]
    if not selection or selection == "pass" then return end

    local max = Core.ROLL_TIERS[selection]
    if max then
        RandomRoll(1, max)
    end
end

---Start a roll for an item from the loot pool.
---Manager-only: broadcasts ROLL_START, posts in raid chat, triggers auto-roll.
---@param itemLink string
function ObisLootAddon:StartLootRoll(itemLink)
    if not self:IsManager() then return end
    if not self.lootPool[itemLink] then return end

    local count = self.lootPool[itemLink].count

    -- Set up item in currentId.items for roll tracking
    self.currentItem = itemLink
    if not self.currentId.items[itemLink] then
        self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {} }
    end

    -- Broadcast ROLL_START so other clients auto-roll
    self:BroadcastRollStart(itemLink)

    -- Post in raid chat
    SendChatMessage("Gewürfelt wird für: " .. itemLink, "RAID")

    -- Register for roll messages
    self:RegisterEvent("CHAT_MSG_SYSTEM")

    -- Auto-roll for loot master's own pre-selection
    self:ExecuteAutoRoll(itemLink)

    -- Update UI
    self:UpdateRollDisplay()
end
```

- [ ] **Step 2: Commit**

```bash
git add LootManager.lua
git commit -m "feat: create LootManager with classification, auto-action, and pre-selection"
```

---

### Task 4: Add pre-roll sync messages to Sync.lua

**Files:**
- Modify: `Sync.lua`

- [ ] **Step 1: Add broadcast functions for PRE_ROLL, ROLL_START, and PRE_ROLL_SYNC**

In `Sync.lua`, after the `RequestSync` function (line 57), add:

```lua

---Broadcast a pre-roll selection to the raid.
---Sent by any player when they change their selection.
---@param itemLink string
---@param playerGuid string
---@param playerName string
---@param selection string
function ObisLootAddon:BroadcastPreRoll(itemLink, playerGuid, playerName, selection)
    if not IsInRaid() then return end
    if not self.currentId.raidId then return end

    local payload = {
        type = "PRE_ROLL",
        raidId = self.currentId.raidId,
        itemLink = itemLink,
        playerGuid = playerGuid,
        playerName = playerName,
        selection = selection,
    }
    self:SendSyncMessage(payload)
end

---Broadcast a roll start signal to the raid (manager-only).
---Triggers auto-roll execution on all clients.
---@param itemLink string
function ObisLootAddon:BroadcastRollStart(itemLink)
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local payload = {
        type = "ROLL_START",
        raidId = self.currentId.raidId,
        itemLink = itemLink,
    }
    self:SendSyncMessage(payload)
end

---Broadcast full loot pool state (raid leader only, for new joiners).
function ObisLootAddon:BroadcastPreRollSync()
    if not IsInRaid() then return end
    if not UnitIsGroupLeader("player") then return end
    if not self.currentId.raidId then return end

    -- Build a slim payload with only preSelections (no rollIDs needed)
    local poolData = {}
    for itemLink, entry in pairs(self.lootPool) do
        if next(entry.preSelections) then
            poolData[itemLink] = { preSelections = entry.preSelections }
        end
    end

    if not next(poolData) then return end

    local payload = {
        type = "PRE_ROLL_SYNC",
        raidId = self.currentId.raidId,
        lootPool = poolData,
    }
    self:SendSyncMessage(payload)
end
```

- [ ] **Step 2: Add receive handlers in OnCommReceived dispatch**

In `Sync.lua`, inside the `OnCommReceived` function, after the `SYNC_REQUEST` elseif block (line 86), add:

```lua
    elseif payload.type == "PRE_ROLL" then
        self:HandlePreRoll(payload, sender)
    elseif payload.type == "ROLL_START" then
        self:HandleRollStart(payload)
    elseif payload.type == "PRE_ROLL_SYNC" then
        self:HandlePreRollSync(payload)
```

- [ ] **Step 3: Add the handler functions**

At the end of `Sync.lua` (after `HandleSyncRequest`), append:

```lua

---Validate that a PRE_ROLL sender matches the claimed playerGuid.
---@param playerGuid string
---@param senderName string
---@return boolean
local function ValidatePreRollSender(playerGuid, senderName)
    for i = 1, 40 do
        local name = GetRaidRosterInfo(i)
        if name and Ambiguate(name, "none") == Ambiguate(senderName, "none") then
            local unitToken = "raid" .. i
            local guid = UnitGUID(unitToken)
            return guid == playerGuid
        end
    end
    return false
end

---Handle incoming pre-roll selection from another player.
---@param payload preRollPayload
---@param sender string
function ObisLootAddon:HandlePreRoll(payload, sender)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    -- Validate sender identity
    if not ValidatePreRollSender(payload.playerGuid, sender) then return end

    -- Create loot pool entry if not exists (item may have been detected via sync)
    if not self.lootPool[payload.itemLink] then
        self.lootPool[payload.itemLink] = {
            rollIDs = {},
            count = 0,
            preSelections = {},
        }
    end

    self.lootPool[payload.itemLink].preSelections[payload.playerGuid] = payload.selection
    self:UpdateLootPopup()
end

---Handle roll start signal from a manager — execute auto-roll.
---@param payload rollStartPayload
function ObisLootAddon:HandleRollStart(payload)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    self:ExecuteAutoRoll(payload.itemLink)
end

---Handle full pre-roll sync from raid leader.
---@param payload preRollSyncPayload
function ObisLootAddon:HandlePreRollSync(payload)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    for itemLink, data in pairs(payload.lootPool) do
        if not self.lootPool[itemLink] then
            self.lootPool[itemLink] = {
                rollIDs = {},
                count = 0,
                preSelections = data.preSelections,
            }
        else
            -- Merge pre-selections (remote wins for unknown players)
            for guid, selection in pairs(data.preSelections) do
                if not self.lootPool[itemLink].preSelections[guid] then
                    self.lootPool[itemLink].preSelections[guid] = selection
                end
            end
        end
    end
    self:UpdateLootPopup()
end
```

- [ ] **Step 4: Extend HandleSyncRequest to also broadcast pre-roll state**

In `Sync.lua`, in `HandleSyncRequest`, after `self:BroadcastFullSync()` (line 141), add:

```lua
    self:BroadcastPreRollSync()
```

- [ ] **Step 5: Commit**

```bash
git add Sync.lua
git commit -m "feat: add PRE_ROLL, ROLL_START, PRE_ROLL_SYNC sync messages"
```

---

### Task 5: Integrate LootManager into Events.lua

**Files:**
- Modify: `Events.lua:101-115` (START_LOOT_ROLL)
- Modify: `Events.lua:280-366` (Commands)

- [ ] **Step 1: Delegate START_LOOT_ROLL to LootManager**

In `Events.lua`, replace the `START_LOOT_ROLL` handler (lines 101-115) with:

```lua
---Detect epic+ items from boss loot the moment they drop
function ObisLootAddon:START_LOOT_ROLL(_, rollID)
    if not IsInRaid() then return end

    local _, _, _, quality, bindOnPickup, _, _, _, _, _, _, _, _, _, itemLink = GetLootRollItemInfo(rollID)
    if not itemLink then return end
    if not Core.IsLootRelevant(quality, 4) then return end

    -- Track in currentId.items as before
    if not self.currentId.items[itemLink] then
        self.currentId.items[itemLink] = { count = 1, gewinner = {}, rolls = {} }
        self:Print("Boss-Loot erkannt: " .. itemLink)
    else
        self.currentId.items[itemLink].count = self.currentId.items[itemLink].count + 1
        self:Print("Boss-Loot erkannt: " .. itemLink .. " x" .. self.currentId.items[itemLink].count)
    end

    -- Delegate to LootManager for classification, auto-action, and loot pool
    self:HandleLootRoll(rollID)
end
```

- [ ] **Step 2: Add /ola lootmaster command**

In `Events.lua`, inside the `Commands` function, before the `elseif cmd == "debug"` block, add:

```lua
    elseif cmd == "lootmaster" then
        ObisLootAddonDB.isLootMaster = not ObisLootAddonDB.isLootMaster
        if ObisLootAddonDB.isLootMaster then
            ObisLootAddon:Print("Loot Master Modus |cff00ff00aktiviert|r")
        else
            ObisLootAddon:Print("Loot Master Modus |cffff0000deaktiviert|r")
        end

    elseif cmd == "loot" then
        ObisLootAddon:ToggleLootPopup()

```

- [ ] **Step 3: Hook /ola post to use StartLootRoll when item is in loot pool**

In `Events.lua`, in the `if cmd == "post" and item then` block (lines 291-298), replace with:

```lua
    if cmd == "post" and item then
        -- If item is in loot pool, use StartLootRoll for auto-roll integration
        if ObisLootAddon.lootPool[item] then
            ObisLootAddon:StartLootRoll(item)
        else
            count = tonumber(count) or 1
            ObisLootAddon.currentItem = item
            ObisLootAddon.currentId.items[item] = { count = count, gewinner = {}, rolls = {} }
            IsReroll = false
            SendChatMessage("Gewürfelt wird für: " .. item, "RAID")
            ObisLootAddon:UpdateRollDisplay()
            ObisLootAddon:RegisterEvent("CHAT_MSG_SYSTEM")
        end
```

- [ ] **Step 4: Hook /ola stop to remove item from loot pool**

In `Events.lua`, in the `elseif cmd == "stop" then` block (lines 300-303), add a line after `ObisLootAddon:SaveId()`:

```lua
        ObisLootAddon:RemoveFromLootPool(ObisLootAddon.currentItem)
```

The full block becomes:
```lua
    elseif cmd == "stop" then
        ObisLootAddon:UnregisterEvent("CHAT_MSG_SYSTEM")
        ObisLootAddon:ErgebnisseAusgeben()
        ObisLootAddon:SaveId()
        ObisLootAddon:RemoveFromLootPool(ObisLootAddon.currentItem)
```

- [ ] **Step 5: Add /ola loot to viewerAllowed**

In `Events.lua`, change the `viewerAllowed` table (line 285) from:

```lua
    local viewerAllowed = { roll = true, dump = true }
```

to:

```lua
    local viewerAllowed = { roll = true, dump = true, loot = true }
```

- [ ] **Step 6: Commit**

```bash
git add Events.lua
git commit -m "feat: integrate LootManager into event handlers and slash commands"
```

---

### Task 6: Create LootPopup.lua — popup UI

**Files:**
- Create: `LootPopup.lua`

- [ ] **Step 1: Create LootPopup.lua**

Create `LootPopup.lua` with the following content:

```lua
--- LootPopup.lua - Popup UI for boss loot pre-selection.
--- Shows detected equipment/token items with MS/OS/TMog/Pass buttons
--- and expandable pre-selection lists.

local AceGUI = LibStub("AceGUI-3.0")
local Core = ObisLootAddon.Core

local PopupFrame = nil
local expandedItems = {} -- tracks which items are expanded

---Build the summary text for pre-selections (e.g. "3 MS, 1 OS")
---@param preSelections {[string]: string}
---@return string
local function BuildSummary(preSelections)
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

---Build the expanded detail text with class-colored names grouped by selection.
---@param preSelections {[string]: string}
---@return string
local function BuildDetailText(preSelections)
    local groups = { mainspec = {}, offspec = {}, transmog = {}, pass = {} }
    for guid, sel in pairs(preSelections) do
        if groups[sel] then
            local player = ObisLootAddon:GetPlayer(guid)
            if player then
                table.insert(groups[sel], player:GetColoredName())
            end
        end
    end

    local lines = {}
    if #groups.mainspec > 0 then
        table.insert(lines, "  Mainspec: " .. table.concat(groups.mainspec, ", "))
    end
    if #groups.offspec > 0 then
        table.insert(lines, "  Offspec: " .. table.concat(groups.offspec, ", "))
    end
    if #groups.transmog > 0 then
        table.insert(lines, "  Transmog: " .. table.concat(groups.transmog, ", "))
    end
    if #groups.pass > 0 then
        table.insert(lines, "  Pass: " .. table.concat(groups.pass, ", "))
    end
    return table.concat(lines, "\n")
end

---Create a selection button (MS/OS/TMog/Pass) for an item.
---@param itemLink string
---@param selection string
---@param label string
---@param currentSelection string?
---@return AceGUIButton
local function CreateSelectionButton(itemLink, selection, label, currentSelection)
    local btn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    btn:SetRelativeWidth(0.1)

    if currentSelection == selection then
        btn:SetText("|cff00ff00" .. label .. "|r")
    else
        btn:SetText(label)
    end

    btn:SetCallback("OnClick", function()
        ObisLootAddon:SetPreSelection(itemLink, selection)
    end)
    return btn
end

---Create a single item row for the popup.
---@param itemLink string
---@param poolEntry lootPoolEntry
---@return AceGUISimpleGroup
local function CreateItemRow(itemLink, poolEntry)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    -- Item icon and label
    local item = Item:CreateFromItemLink(itemLink)
    local itemText = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    itemText:SetRelativeWidth(0.3)
    itemText:SetImage(item:GetItemIcon() --[[@as number]])
    itemText:SetText(itemLink .. (poolEntry.count > 1 and " x" .. poolEntry.count or ""))
    itemText:SetCallback("OnEnter", function()
---@diagnostic disable-next-line: invisible
        GameTooltip:SetOwner(itemText.frame, "ANCHOR_TOP")
        GameTooltip:SetHyperlink(itemLink)
        GameTooltip:Show()
    end)
    itemText:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    group:AddChild(itemText)

    -- Selection buttons
    local myGuid = UnitGUID("player")
    local currentSel = poolEntry.preSelections[myGuid]

    group:AddChild(CreateSelectionButton(itemLink, "mainspec", "MS", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "offspec", "OS", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "transmog", "TMog", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "pass", "Pass", currentSel))

    -- Summary label
    local summary = AceGUI:Create("Label") --[[@as AceGUILabel]]
    summary:SetRelativeWidth(0.15)
    summary:SetText(BuildSummary(poolEntry.preSelections))
    group:AddChild(summary)

    -- Expand/collapse button
    local isExpanded = expandedItems[itemLink]
    local expandBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.05)
    expandBtn:SetText(isExpanded and "▲" or "▼")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        ObisLootAddon:UpdateLootPopup()
    end)
    group:AddChild(expandBtn)

    -- Expanded detail section
    if isExpanded then
        -- Roll starten button (loot master / manager only)
        if ObisLootAddon:IsManager() then
            local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
            rollBtn:SetRelativeWidth(0.3)
            rollBtn:SetText("Roll starten")
            rollBtn:SetCallback("OnClick", function()
                ObisLootAddon:StartLootRoll(itemLink)
            end)
            group:AddChild(rollBtn)
        end

        -- Pre-selection detail list
        local detailText = BuildDetailText(poolEntry.preSelections)
        if detailText ~= "" then
            local detail = AceGUI:Create("Label") --[[@as AceGUILabel]]
            detail:SetFullWidth(true)
            detail:SetText(detailText)
            group:AddChild(detail)
        end
    end

    return group
end

---Update or create the loot popup window.
function ObisLootAddon:UpdateLootPopup()
    -- If loot pool is empty, close popup
    if not next(self.lootPool) then
        if PopupFrame then
            PopupFrame:Release()
            PopupFrame = nil
        end
        return
    end

    -- Create frame if needed
    if not PopupFrame then
        PopupFrame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
        PopupFrame:SetTitle("Boss Loot")
        PopupFrame:SetWidth(550)
        PopupFrame:SetHeight(350)
        PopupFrame:SetLayout("Fill")
        PopupFrame:SetCallback("OnClose", function(widget)
            AceGUI:Release(widget)
            PopupFrame = nil
        end)
---@diagnostic disable-next-line: invisible
        PopupFrame.statustext:GetParent():Hide()
    end

    -- Clear and rebuild content
    PopupFrame:ReleaseChildren()

    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    for itemLink, poolEntry in pairs(self.lootPool) do
        scroll:AddChild(CreateItemRow(itemLink, poolEntry))

        -- Separator between items
        local sep = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
        sep:SetFullWidth(true)
        scroll:AddChild(sep)
    end

    PopupFrame:AddChild(scroll)
end

---Toggle the loot popup visibility.
function ObisLootAddon:ToggleLootPopup()
    if PopupFrame and PopupFrame:IsShown() then
        PopupFrame:Release()
        PopupFrame = nil
    else
        self:UpdateLootPopup()
    end
end
```

- [ ] **Step 2: Commit**

```bash
git add LootPopup.lua
git commit -m "feat: create LootPopup with expandable item rows and pre-selection buttons"
```

---

### Task 7: Update TOC load order

**Files:**
- Modify: `ObisLootAddon.toc`

- [ ] **Step 1: Add new files to TOC**

In `ObisLootAddon.toc`, in the addon core section, add `LootManager.lua` after `Sync.lua`:

```toc
Sync.lua
LootManager.lua
DebugMode.lua
```

In the UI section, add `LootPopup.lua` after `MainRosterGUI.lua`:

```toc
MainRosterGUI.lua
LootPopup.lua
```

- [ ] **Step 2: Commit**

```bash
git add ObisLootAddon.toc
git commit -m "feat: add LootManager.lua and LootPopup.lua to TOC load order"
```

---

### Task 8: Verify full integration

- [ ] **Step 1: Verify TOC load order**

Check that `ObisLootAddon.toc` lists:
1. Libraries: ... AceSerializer → ChatThrottleLib → AceComm → AceGUI → LibDBIcon
2. Core: classes → ObisLoot → player → Core → Events → TradeAssistant → Sync → **LootManager** → DebugMode
3. UI: gui → liverolls → MainRosterGUI → **LootPopup**

- [ ] **Step 2: Verify all new functions are reachable**

Grep for key functions:
- `HandleLootRoll` — defined in `LootManager.lua`, called from `Events.lua:START_LOOT_ROLL`
- `SetPreSelection` — defined in `LootManager.lua`, called from `LootPopup.lua` buttons
- `StartLootRoll` — defined in `LootManager.lua`, called from `LootPopup.lua` and `Events.lua`
- `ExecuteAutoRoll` — defined in `LootManager.lua`, called from `Sync.lua:HandleRollStart` and self
- `BroadcastPreRoll` — defined in `Sync.lua`, called from `LootManager.lua`
- `BroadcastRollStart` — defined in `Sync.lua`, called from `LootManager.lua`
- `UpdateLootPopup` — defined in `LootPopup.lua`, called from `LootManager.lua` and `Sync.lua`
- `RemoveFromLootPool` — defined in `LootManager.lua`, called from `Events.lua`

- [ ] **Step 3: Verify slash commands**

- `/ola lootmaster` — toggles `ObisLootAddonDB.isLootMaster`, manager-only
- `/ola loot` — toggles popup, viewer-allowed
- `/ola post <item>` — uses `StartLootRoll` when item is in loot pool
- `/ola stop` — removes item from loot pool after winner determination

- [ ] **Step 4: Verify sync message types**

Grep for message type strings — should find:
- `"PRE_ROLL"`: broadcast in `Sync.lua`, dispatched in `OnCommReceived`, handled by `HandlePreRoll`
- `"ROLL_START"`: broadcast in `Sync.lua`, dispatched in `OnCommReceived`, handled by `HandleRollStart`
- `"PRE_ROLL_SYNC"`: broadcast in `Sync.lua`, dispatched in `OnCommReceived`, handled by `HandlePreRollSync`

- [ ] **Step 5: Final commit**

```bash
git add -A
git commit -m "feat: complete loot pre-roll and auto-pass system"
```
