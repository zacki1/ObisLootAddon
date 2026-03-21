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
        count = itemData.count,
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
            count = payload.count or #payload.gewinner,
            rolls = {},
            gewinner = payload.gewinner,
            traded = payload.traded,
        }
    else
        itemData.gewinner = payload.gewinner
        itemData.traded = payload.traded
    end
    self:SaveId()
    self:UpdateRollDisplay()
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
    self:UpdateRollDisplay()
end

---Respond to a sync request (raid leader only to avoid broadcast storm).
---@param payload syncRequestPayload
function ObisLootAddon:HandleSyncRequest(payload)
    if not UnitIsGroupLeader("player") then return end
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    self:BroadcastFullSync()
end
