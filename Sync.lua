--- Sync.lua - AceComm-based winner synchronization across raid members.
--- Managers broadcast winner updates; all members receive and merge silently.

local COMM_PREFIX = "ObiLoot"
local Core = ObisLootAddon.Core

function ObisLootAddon:RegisterSync()
    self:RegisterComm(COMM_PREFIX)
end

---Copy rolls for sending with only the player data receivers need.
---@param rolls roll[]?
---@return roll[]
local function SlimRolls(rolls)
    local slim = {}
    for i, roll in ipairs(rolls or {}) do
        local player = roll.player
        slim[i] = {
            player = { guid = player.guid, name = player.name, class = player.class, isMain = player.isMain },
            roll = roll.roll,
            rollArt = roll.rollArt,
            variantLink = roll.variantLink,
            traded = roll.traded,
            wins = roll.wins,
        }
    end
    return slim
end

---Broadcast a single item's winner data to the raid.
---Manager-only: called after winner determination, manual change, or trade.
---@param itemLink string
---@param closed boolean? True when the roll has ended and nobody has to choose anymore
function ObisLootAddon:BroadcastWinners(itemLink, closed)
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
        gewinner = SlimRolls(itemData.gewinner),
        traded = itemData.traded,
        bossName = itemData.bossName,
        difficulty = itemData.difficulty,
        isToken = itemData.isToken,
        variants = itemData.variants,
        rolls = SlimRolls(itemData.rolls),
        closed = closed,
    }
    self:SendSyncMessage(payload)
end

---Broadcast the entire items table to the raid (for new members).
---Manager-only: called in response to SYNC_REQUEST.
function ObisLootAddon:BroadcastFullSync()
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local items = {}
    for itemLink, itemData in pairs(self.currentId.items) do
        items[itemLink] = {
            count = itemData.count,
            gewinner = SlimRolls(itemData.gewinner),
            rolls = SlimRolls(itemData.rolls),
            traded = itemData.traded,
            bossName = itemData.bossName,
            difficulty = itemData.difficulty,
            isToken = itemData.isToken,
            variants = itemData.variants,
        }
    end

    local payload = {
        type = "FULL_SYNC",
        raidId = self.currentId.raidId,
        items = items,
        dropOrder = self.currentId.dropOrder,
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
---@param tied roll[]? Reroll: only these players may roll
function ObisLootAddon:BroadcastRollStart(itemLink, tied)
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local itemData = self.currentId.items[itemLink] or {}
    local payload = {
        type = "ROLL_START",
        raidId = self.currentId.raidId,
        itemLink = itemLink,
        bossName = itemData.bossName,
        difficulty = itemData.difficulty,
    }
    if tied then
        -- An own type: older versions would let everybody roll again
        payload.type = "REROLL_START"
        payload.guids = {}
        for i, roll in ipairs(tied) do payload.guids[i] = roll.player.guid end
    end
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

---Broadcast loot master status change to the raid (manager-only).
---@param active boolean
function ObisLootAddon:BroadcastLootMaster(active)
    if not IsInRaid() then return end
    if not self:IsManager() then return end
    if not self.currentId.raidId then return end

    local payload = {
        type = "LOOT_MASTER",
        raidId = self.currentId.raidId,
        active = active,
        playerName = UnitName("player"),
    }
    self:SendSyncMessage(payload)
end

---Serialize and send a payload to the raid channel.
---@param payload table
function ObisLootAddon:SendSyncMessage(payload)
    local serialized = self:Serialize(payload)
    self:SendCommMessage(COMM_PREFIX, serialized, "RAID")
end

---Message types only raid leader, assists or the announced loot master may send.
local MANAGER_ONLY = {
    WINNERS = true,
    FULL_SYNC = true,
    ROLL_START = true,
    REROLL_START = true,
    PRE_ROLL_SYNC = true,
    LOOT_MASTER = true,
}

---Name of the loot master announced by a manager. Stays valid if they lose assist.
local announcedLootMaster = nil

---@param sender string
---@return boolean
local function IsManagerSender(sender)
    local senderName = Ambiguate(sender, "none")
    for i = 1, 40 do
        local name, rank = GetRaidRosterInfo(i)
        if name and Ambiguate(name, "none") == senderName then
            return Core.IsManager(rank) or senderName == announcedLootMaster
        end
    end
    return false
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
    if MANAGER_ONLY[payload.type] and not IsManagerSender(sender) then return end

    if payload.type == "WINNERS" then
        self:HandleWinnersSync(payload, sender)
    elseif payload.type == "FULL_SYNC" then
        self:HandleFullSync(payload)
    elseif payload.type == "SYNC_REQUEST" then
        self:HandleSyncRequest(payload)
    elseif payload.type == "PRE_ROLL" then
        self:HandlePreRoll(payload, sender)
    elseif payload.type == "ROLL_START" or payload.type == "REROLL_START" then
        self:HandleRollStart(payload)
    elseif payload.type == "PRE_ROLL_SYNC" then
        self:HandlePreRollSync(payload)
    elseif payload.type == "LOOT_MASTER" then
        self:HandleLootMasterSync(payload, sender)
    end
end

---Local key of an item from a message: the exact link, or a variant of the same
---boss kill if the local entry was stored under a different variant's link.
---@param payload {itemLink: string, bossName: string?, difficulty: integer?}
---@return string? key nil if the item is unknown
function ObisLootAddon:FindLocalKey(payload)
    if self.currentId.items[payload.itemLink] then return payload.itemLink end
    return Core.FindGroupKey(Core.ExtractItemID(payload.itemLink),
        self.currentId.items, payload.bossName, payload.difficulty)
end

---Copies of an item the local player has won but not received yet.
---@param itemLink string
---@return integer
function ObisLootAddon:CountOwnOpenWins(itemLink)
    local count, myGuid = 0, UnitGUID("player")
    local itemData = self.currentId.items[itemLink]
    for _, winner in ipairs(itemData and itemData.gewinner or {}) do
        if winner.player.guid == myGuid and not self:IsTraded(itemLink, myGuid, winner) then count = count + 1 end
    end
    return count
end

---Merge a single item's winner data from a manager.
---@param payload syncWinnersPayload
---@param sender string?
function ObisLootAddon:HandleWinnersSync(payload, sender)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    local localKey = self:FindLocalKey(payload) or payload.itemLink
    local itemData = self.currentId.items[localKey]
    local ownWins = self:CountOwnOpenWins(localKey)

    if not itemData then
        self.currentId.items[payload.itemLink] = {
            count = payload.count or #payload.gewinner,
            rolls = payload.rolls or {},
            gewinner = payload.gewinner,
            traded = payload.traded,
            bossName = payload.bossName,
            difficulty = payload.difficulty,
            isToken = payload.isToken,
            variants = payload.variants,
        }
        if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
        table.insert(self.currentId.dropOrder, payload.itemLink)
    else
        itemData.count = payload.count or itemData.count
        itemData.gewinner = payload.gewinner
        itemData.traded = payload.traded
        if payload.variants then
            itemData.variants = payload.variants
        end
        if payload.rolls then
            itemData.rolls = payload.rolls
        end
    end
    -- Roll is over: stop asking for a pre-selection
    if payload.closed or #payload.gewinner >= (payload.count or 1) then
        self.lootPool[localKey] = nil
        self.lootPool[payload.itemLink] = nil
        if self.remoteRoll == localKey then self.remoteRoll, self.rolledItem = nil, nil end
    end
    self:SaveId()
    self:UpdateRollDisplay()

    if self:CountOwnOpenWins(localKey) > ownWins then
        local holder = announcedLootMaster or sender and Ambiguate(sender, "none")
        self:ShowNotice("Du hast gewonnen: " .. localKey .. (holder and " - hol es bei " .. holder .. " ab" or ""), true)
    end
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
            local known = self.currentId.items[itemLink]
            itemData.present = known and known.present  -- not part of the sync
            self.currentId.items[itemLink] = itemData
            if #itemData.gewinner >= (itemData.count or 1) then
                self.lootPool[itemLink] = nil
                if self.remoteRoll == itemLink then self.remoteRoll, self.rolledItem = nil, nil end
            end
        end
    end
    if payload.dropOrder then
        self.currentId.dropOrder = payload.dropOrder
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
    self:BroadcastPreRollSync()
end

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
    self:UpdatePreSelection(payload.itemLink)
end

---Handle the start of a roll or reroll by a manager: roll the saved choice.
---@param payload rollStartPayload
function ObisLootAddon:HandleRollStart(payload)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    local itemLink = self:FindLocalKey(payload)
    if not itemLink then
        -- Not dropped here, e.g. a manual /ola post
        itemLink = payload.itemLink
        self.currentId.items[itemLink] = { count = 1, gewinner = {}, rolls = {}, bossName = payload.bossName, difficulty = payload.difficulty }
        self:AppendDropOrder(itemLink)
    end
    if not self.lootPool[itemLink] then
        self.lootPool[itemLink] = {
            rollIDs = {},
            count = 1,
            preSelections = {},
        }
    end

    self.remoteRoll, self.rolledItem = itemLink, nil
    if payload.guids then
        local isTied = false
        for _, guid in ipairs(payload.guids) do isTied = isTied or guid == UnitGUID("player") end
        -- The roll of the others stands
        if not isTied then self.rolledItem = itemLink end
    end
    self:ExecuteAutoRoll(itemLink)
    self:UpdateLootPopup()
    self:NoticeMissedRoll(itemLink)
end

---Tell the player about a roll they would not see because the panel is closed.
---@param itemLink string
function ObisLootAddon:NoticeMissedRoll(itemLink)
    local myGuid = UnitGUID("player")
    if not self:IsPanelKeptClosed() or self.rolledItem == itemLink
        or self.lootPool[itemLink].preSelections[myGuid] then return end
    local _, class = UnitClass("player")
    if not Core.WasPresent(myGuid, self.currentId.items[itemLink])
        or not self:CanClassUseItem(class, itemLink) then return end
    self:ShowNotice("Gewürfelt wird für: " .. itemLink .. " - auswählen mit /ola loot")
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

---Handle loot master status change from another player.
---If someone activates loot master, deactivate locally to ensure only one.
---@param payload lootMasterPayload
---@param sender string
function ObisLootAddon:HandleLootMasterSync(payload, sender)
    if not self.currentId.raidId then return end
    if payload.raidId ~= self.currentId.raidId then return end

    local senderName = Ambiguate(sender, "none")
    if payload.active then
        announcedLootMaster = senderName
    elseif announcedLootMaster == senderName then
        announcedLootMaster = nil
    end

    if payload.active then
        -- Another player claimed loot master — deactivate ours
        if ObisLootCharDB.isLootMaster then
            ObisLootCharDB.isLootMaster = false
            self:Print("Loot Master wurde von " .. payload.playerName .. " übernommen.")
        else
            self:Print(payload.playerName .. " ist jetzt Loot Master.")
        end
    else
        self:Print(payload.playerName .. " ist nicht mehr Loot Master.")
    end
    self:RefreshSettings()
end

