--- LootManager.lua - Loot detection, item classification, auto-pass/collect,
--- pre-selection state, and auto-roll execution.

local Core = ObisLootAddon.Core

---Classify an item from START_LOOT_ROLL.
---Equipment/Token = BoP + Epic+ quality. Everything else = cosmetic.
---@param rollID integer
---@return boolean isEquipment, string? itemLink, boolean canDisenchant
function ObisLootAddon:ClassifyLootItem(rollID)
    local _, _, _, quality, bindOnPickup, _, _, canDisenchant = GetLootRollItemInfo(rollID)
    local itemLink = GetLootRollItemLink(rollID)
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
        local isToken, setName = false, nil
        if ObisLootAddonDB.tokenHandling then
            isToken, setName = self:IsSetItem(itemLink)
        end
        self.lootPool[itemLink] = {
            rollIDs = { rollID },
            count = 1,
            preSelections = {},
            isToken = isToken or nil,
            setName = setName,
            tokenInfo = {},
        }
        -- If it's a token, start inspecting raid members for set piece data
        if isToken and setName then
            self:InspectRaidForToken(itemLink, setName)
        end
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
        local isToken = self.lootPool[itemLink].isToken or false
        self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {}, isToken = isToken }
    end

    -- Post in raid chat and local notification
    self:Print("Roll gestartet: " .. itemLink)
    if IsInRaid() then
        SendChatMessage("Gewürfelt wird für: " .. itemLink, "RAID")
    end

    -- Register for roll messages
    self:RegisterEvent("CHAT_MSG_SYSTEM")

    -- Broadcast ROLL_START so other clients auto-roll
    self:BroadcastRollStart(itemLink)

    -- Auto-roll for loot master's own pre-selection
    self:ExecuteAutoRoll(itemLink)

    -- Update UI
    self:UpdateRollDisplay()
end
