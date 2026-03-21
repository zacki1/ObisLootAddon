# Winner Synchronization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Synchronize loot winners across all raid members in real-time via AceComm, so every player's GUI reflects the current winner state.

**Architecture:** A new `Sync.lua` module registers an AceComm prefix (`"ObiLoot"`) and handles three message types: `WINNERS` (single item update), `FULL_SYNC` (entire items table), and `SYNC_REQUEST` (new member asks for data). Managers broadcast on winner events; all members receive and merge silently. Serialization via AceSerializer-3.0.

**Tech Stack:** AceComm-3.0, AceSerializer-3.0 (both already bundled in libs/Ace3/)

---

## File Structure

| File | Action | Responsibility |
|------|--------|---------------|
| `Sync.lua` | Create | All comm logic: register prefix, serialize/deserialize, send/receive, merge |
| `ObisLootAddon.toc` | Modify | Add AceComm-3.0, AceSerializer-3.0 libs and Sync.lua to load order |
| `ObisLoot.lua` | Modify | Embed `AceComm-3.0` and `AceSerializer-3.0` into addon object |
| `Events.lua` | Modify | Call `self:BroadcastWinners()` after winner determination and trade events |
| `gui.lua` | Modify | Call `BroadcastWinners()` + `SaveId()` after `ChangeWinner` |
| `classes.lua` | Modify | Add `syncMessage` type annotations |

---

### Task 1: Add AceComm and AceSerializer to TOC and embed in addon

**Files:**
- Modify: `ObisLootAddon.toc:10-17`
- Modify: `ObisLoot.lua:4`

- [ ] **Step 1: Add library files to TOC**

In `ObisLootAddon.toc`, add the two library paths after the existing AceConsole line:

```
libs/Ace3/AceSerializer-3.0/AceSerializer-3.0.lua
libs/Ace3/AceComm-3.0/ChatThrottleLib.lua
libs/Ace3/AceComm-3.0/AceComm-3.0.lua
```

Note: AceComm-3.0 requires ChatThrottleLib — it must be loaded before AceComm-3.0.lua.

The libraries section should look like:
```toc
# Libraries
libs/Ace3/LibStub/LibStub.lua
libs/Ace3/CallbackHandler-1.0/CallbackHandler-1.0.lua
libs/Ace3/AceAddon-3.0/AceAddon-3.0.lua
libs/Ace3/AceDB-3.0/AceDB-3.0.lua
libs/Ace3/AceEvent-3.0/AceEvent-3.0.lua
libs/Ace3/AceConsole-3.0/AceConsole-3.0.lua
libs/Ace3/AceSerializer-3.0/AceSerializer-3.0.lua
libs/Ace3/AceComm-3.0/ChatThrottleLib.lua
libs/Ace3/AceComm-3.0/AceComm-3.0.lua
libs/Ace3/AceGUI-3.0/AceGUI-3.0.lua
libs/LibDBIcon-1.0/embeds.xml
```

- [ ] **Step 2: Add Sync.lua to TOC load order**

In `ObisLootAddon.toc`, add `Sync.lua` after `TradeAssistant.lua` in the addon core section:

```toc
# Addon core (load order matters)
classes.lua
ObisLoot.lua
player.lua
Core.lua
Events.lua
TradeAssistant.lua
Sync.lua
DebugMode.lua
```

- [ ] **Step 3: Embed AceComm and AceSerializer in addon object**

In `ObisLoot.lua`, change line 4 from:
```lua
_G.ObisLootAddon = LibStub("AceAddon-3.0"):NewAddon("ObisLootAddon", "AceEvent-3.0", "AceConsole-3.0")
```
to:
```lua
_G.ObisLootAddon = LibStub("AceAddon-3.0"):NewAddon("ObisLootAddon", "AceEvent-3.0", "AceConsole-3.0", "AceComm-3.0", "AceSerializer-3.0")
```

- [ ] **Step 4: Commit**

```bash
git add ObisLootAddon.toc ObisLoot.lua
git commit -m "feat: embed AceComm-3.0 and AceSerializer-3.0 for winner sync"
```

---

### Task 2: Add sync message type annotations

**Files:**
- Modify: `classes.lua`

- [ ] **Step 1: Add sync message type definitions**

At the end of `classes.lua`, add:

```lua
---@class syncWinnersPayload
---@field type "WINNERS"
---@field raidId string
---@field itemLink string
---@field gewinner roll[]
---@field traded {[string]: string}?

---@class syncFullPayload
---@field type "FULL_SYNC"
---@field raidId string
---@field items itemDict

---@class syncRequestPayload
---@field type "SYNC_REQUEST"
---@field raidId string
```

- [ ] **Step 2: Commit**

```bash
git add classes.lua
git commit -m "feat: add sync message type annotations"
```

---

### Task 3: Create Sync.lua — broadcast functions

**Files:**
- Create: `Sync.lua`

- [ ] **Step 1: Create Sync.lua with prefix registration and broadcast functions**

Create `Sync.lua` with the following content:

```lua
--- Sync.lua - AceComm-based winner synchronization across raid members.
--- Managers broadcast winner updates; all members receive and merge silently.

local COMM_PREFIX = "ObiLoot"

function ObisLootAddon:RegisterSync()
    self:RegisterComm(COMM_PREFIX)
end

---Broadcast a single item's winner data to the raid.
---Manager-only: called after winner determination, manual change, or trade.
---@param itemLink string
function ObisLootAddon:BroadcastWinners(itemLink)
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local itemData = self.currentId.items[itemLink]
    if not itemData then return end

    local payload = {
        type = "WINNERS",
        raidId = self.currentId.raidId,
        itemLink = itemLink,
        gewinner = itemData.gewinner,
        traded = itemData.traded,
    }
    self:SendSyncMessage(payload)
end

---Broadcast the entire items table to the raid (for new members).
---Manager-only: called in response to SYNC_REQUEST.
function ObisLootAddon:BroadcastFullSync()
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local payload = {
        type = "FULL_SYNC",
        raidId = self.currentId.raidId,
        items = self.currentId.items,
    }
    self:SendSyncMessage(payload)
end

---Request a full sync from any manager in the raid.
function ObisLootAddon:RequestSync()
    if not IsInRaid() then return end
    if not self.currentId.raidId then return end

    local payload = {
        type = "SYNC_REQUEST",
        raidId = self.currentId.raidId,
    }
    self:SendSyncMessage(payload)
end

---Serialize and send a payload to the raid channel.
---@param payload table
function ObisLootAddon:SendSyncMessage(payload)
    local serialized = self:Serialize(payload)
    self:SendCommMessage(COMM_PREFIX, serialized, "RAID")
end
```

- [ ] **Step 2: Commit**

```bash
git add Sync.lua
git commit -m "feat: add Sync.lua with broadcast functions"
```

---

### Task 4: Add receive and merge logic to Sync.lua

**Files:**
- Modify: `Sync.lua`

- [ ] **Step 1: Add the OnCommReceived handler**

Append the following to `Sync.lua`:

```lua
---AceComm callback: dispatches incoming messages by type.
---@param prefix string
---@param message string
---@param distribution string
---@param sender string
function ObisLootAddon:OnCommReceived(prefix, message, distribution, sender)
    if prefix ~= COMM_PREFIX then return end

    -- Ignore own messages
    local myName = UnitName("player")
    if sender == myName or Ambiguate(sender, "none") == myName then return end

    local success, payload = self:Deserialize(message)
    if not success or type(payload) ~= "table" then return end

    if payload.type == "WINNERS" then
        self:HandleWinnersSync(payload)
    elseif payload.type == "FULL_SYNC" then
        self:HandleFullSync(payload)
    elseif payload.type == "SYNC_REQUEST" then
        self:HandleSyncRequest(payload)
    end
end

---Merge a single item's winner data from a manager.
---@param payload syncWinnersPayload
function ObisLootAddon:HandleWinnersSync(payload)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    local itemData = self.currentId.items[payload.itemLink]
    if not itemData then
        -- Item not yet known locally, create it
        self.currentId.items[payload.itemLink] = {
            count = #payload.gewinner,
            rolls = {},
            gewinner = payload.gewinner,
            traded = payload.traded,
        }
    else
        itemData.gewinner = payload.gewinner
        itemData.traded = payload.traded
    end
    self:SaveId()
end

---Merge full sync from a manager into local items.
---Preserves local roll data for the currently active item to avoid
---overwriting an in-progress roll.
---@param payload syncFullPayload
function ObisLootAddon:HandleFullSync(payload)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    for itemLink, itemData in pairs(payload.items) do
        if itemLink == self.currentItem and self.currentId.items[itemLink] then
            -- Active roll in progress: only merge winner/traded data, keep local rolls
            self.currentId.items[itemLink].gewinner = itemData.gewinner
            self.currentId.items[itemLink].traded = itemData.traded
        else
            self.currentId.items[itemLink] = itemData
        end
    end
    self:SaveId()
end

---Respond to a sync request (manager only).
---@param payload syncRequestPayload
function ObisLootAddon:HandleSyncRequest(payload)
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    self:BroadcastFullSync()
end
```

- [ ] **Step 2: Commit**

```bash
git add Sync.lua
git commit -m "feat: add receive and merge logic for sync messages"
```

---

### Task 5: Register sync on initialize and request sync on raid join

**Files:**
- Modify: `ObisLoot.lua:41-55` (OnInitialize)
- Modify: `Events.lua` (GROUP_ROSTER_UPDATE)

- [ ] **Step 1: Call RegisterSync in OnInitialize**

In `ObisLoot.lua`, inside `OnInitialize()`, add after the last `RegisterEvent` line:

```lua
    self:RegisterSync()
```

- [ ] **Step 2: Request sync when joining a raid with existing data**

In `Events.lua`, inside `GROUP_ROSTER_UPDATE()`, after the block that resumes an existing raid ID from History (the `if ObisLootAddonDB.History[raidId] then` branch), add a sync request when joining a raid that already has data. After the `ObisLootAddonDB.Ids[0] = self.currentId` line (end of the raidId change block), add:

```lua
        -- Request winner data from managers
        if not self:IsManager() then
            self:RequestSync()
        end
```

- [ ] **Step 3: Commit**

```bash
git add ObisLoot.lua Events.lua
git commit -m "feat: register sync on init, request sync on raid join"
```

---

### Task 6: Broadcast after winner determination

**Files:**
- Modify: `Events.lua:46-67` (ErgebnisseAusgeben)

- [ ] **Step 1: Add BroadcastWinners call after winners are set**

In `Events.lua`, in the `ErgebnisseAusgeben` function, add `self:BroadcastWinners(self.currentItem)` after each place where `itemData.gewinner` is assigned. Specifically:

After `itemData.gewinner = gewinner` on the `#gewinner == itemData.count` branch (line 57), and after `itemData.gewinner = gewinner` on the `#gewinner > itemData.count` branch (line 59), add:

```lua
        self:BroadcastWinners(self.currentItem)
```

The function should look like:
```lua
function ObisLootAddon:ErgebnisseAusgeben()
    local itemData = self.currentId.items[self.currentItem]
    table.sort(itemData.rolls, Core.SortRolls)
    local gewinner = Core.ErmittleGewinner(itemData.rolls, itemData.count, self.currentId.items)

    for _, win in pairs(gewinner) do
        local msg = win.rollArt .. ": " .. win.player.name .. " hat mit " .. win.roll .. " gewonnen!"
        SendChatMessage(msg, "RAID")
    end

    if #gewinner == itemData.count then
        itemData.gewinner = gewinner
        self:BroadcastWinners(self.currentItem)
    elseif #gewinner > itemData.count then
        itemData.gewinner = gewinner
        self:BroadcastWinners(self.currentItem)
        SendChatMessage("Unentschieden! Bitte \"/ola reroll\" ausführen", "RAID")
    else
        SendChatMessage("Fehler beim ermitteln der Gewinner", "RAID")
        if self.currentItem then
            self.currentId.items[self.currentItem] = nil
        end
    end
end
```

- [ ] **Step 2: Commit**

```bash
git add Events.lua
git commit -m "feat: broadcast winners after roll determination"
```

---

### Task 7: Broadcast after manual winner change and fix missing SaveId

**Files:**
- Modify: `gui.lua:35-43` (ChangeWinner)

- [ ] **Step 1: Add SaveId and BroadcastWinners to ChangeWinner**

In `gui.lua`, replace the `ChangeWinner` function with:

```lua
local function ChangeWinner(widget, event, index)
	local item = widget:GetUserData("item")
	local gewinner = widget:GetUserData("winner")
	for _, winner in pairs(ObisLootAddonDB.Ids[0].items[item].gewinner) do
		if winner.player.guid == gewinner.player.guid then
			winner.player = ObisLootAddon:GetPlayer(widget.list[index])
		end
	end
	ObisLootAddon:SaveId()
	ObisLootAddon:BroadcastWinners(item)
end
```

This also fixes the existing bug where `SaveId()` was not called after changing a winner.

- [ ] **Step 2: Commit**

```bash
git add gui.lua
git commit -m "fix: persist and broadcast manual winner changes"
```

---

### Task 8: Broadcast after trade completion

**Files:**
- Modify: `TradeAssistant.lua:86-94` (MarkAsTraded)

- [ ] **Step 1: Add BroadcastWinners call after marking as traded**

In `TradeAssistant.lua`, in the `MarkAsTraded` function, add a broadcast call after `self:SaveId()`:

```lua
function ObisLootAddon:MarkAsTraded(itemLink, winnerGuid)
    local itemData = self.currentId.items[itemLink]
    if not itemData then return end

    if not itemData.traded then itemData.traded = {} end
    itemData.traded[winnerGuid] = date("%Y-%m-%d %H:%M")
    self:SaveId()
    self:BroadcastWinners(itemLink)
    self:Print("Handel abgeschlossen für " .. itemLink)
end
```

- [ ] **Step 2: Commit**

```bash
git add TradeAssistant.lua
git commit -m "feat: broadcast winner update after trade completion"
```

---

### Task 9: Verify full integration

- [ ] **Step 1: Verify TOC load order is correct**

Run: check that `ObisLootAddon.toc` lists files in this order:
1. LibStub → CallbackHandler → AceAddon → AceDB → AceEvent → AceConsole → **AceSerializer** → **ChatThrottleLib** → **AceComm** → AceGUI → LibDBIcon
2. classes → ObisLoot → player → Core → Events → TradeAssistant → **Sync** → DebugMode
3. gui → liverolls → MainRosterGUI

- [ ] **Step 2: Verify all broadcast call sites**

Grep for `BroadcastWinners` — should appear in exactly 4 locations:
- `Sync.lua` — function definition
- `Events.lua` — in `ErgebnisseAusgeben` (2 calls, one per winning branch)
- `gui.lua` — in `ChangeWinner`
- `TradeAssistant.lua` — in `MarkAsTraded`

- [ ] **Step 3: Verify no circular dependencies**

`Sync.lua` only calls `self:` methods (inherited from addon object) and WoW globals. No file imports needed.

- [ ] **Step 4: Final commit**

```bash
git add -A
git commit -m "feat: complete winner synchronization via AceComm"
```
