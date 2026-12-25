--- LootManager.lua - Loot detection, item classification, auto-pass/collect,
--- pre-selection state, and auto-roll execution.

local Core = ObisLootAddon.Core

---Classify an item from START_LOOT_ROLL.
---Epic+ quality items are relevant loot. Everything else is ignored.
---@param rollID integer
---@return boolean isRelevant, string? itemLink
function ObisLootAddon:ClassifyLootItem(rollID)
    local _, _, _, quality = GetLootRollItemInfo(rollID)
    local itemLink = GetLootRollItemLink(rollID)
    if not itemLink then return false, nil end
    if not Core.IsLootRelevant(quality, 4) then return false, nil end
    return true, itemLink
end

---Handle a detected loot roll: classify, auto-act, and add to loot pool.
---Called from START_LOOT_ROLL event handler.
---@param rollID integer
---@param key string Entry in currentId.items this drop belongs to
function ObisLootAddon:HandleLootRoll(rollID, key)
    local isRelevant, itemLink = self:ClassifyLootItem(rollID)
    if not itemLink then return end
    if not isRelevant then return end

    -- Auto-action for epic+ items
    if ObisLootCharDB.isLootMaster then
        -- Loot master: auto-roll lowest priority to collect all items
        -- Prefer transmog > disenchant > greed > need (last-resort fallback)
        local _, _, _, _, _, canNeed, canGreed, canDisenchant, _, _, _, _, canTransmog = GetLootRollItemInfo(rollID)
        if canTransmog then
            RollOnLoot(rollID, 4) -- Transmog
        elseif canDisenchant then
            RollOnLoot(rollID, LOOT_ROLL_TYPE_DISENCHANT)
        elseif canGreed then
            RollOnLoot(rollID, LOOT_ROLL_TYPE_GREED)
        elseif canNeed then
            RollOnLoot(rollID, LOOT_ROLL_TYPE_NEED)
        else
            self:Print("Loot Master: " .. (itemLink or "item") ..
                " kann nicht automatisch aufgesammelt werden – bitte manuell würfeln.")
        end
    elseif ObisLootCharDB.autoPass then
        -- Everyone else: auto-pass (only when enabled via prompt)
        RollOnLoot(rollID, LOOT_ROLL_TYPE_PASS)
    end

    -- Add to loot pool for pre-selection
    self:AddToLootPool(key, rollID)
end

---Add an item to the loot pool, or count up if it is already pending.
---@param itemLink string
---@param rollID integer
function ObisLootAddon:AddToLootPool(itemLink, rollID)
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
    else
        -- Another copy or variant: just add rollID and increment count
        table.insert(self.lootPool[itemLink].rollIDs, rollID)
        self.lootPool[itemLink].count = self.lootPool[itemLink].count + 1
    end
    -- The loot master sees who could use the item
    if self:IsManager() then self:InspectRaid() end
    -- Show/update popup
    self:UpdateLootPopup()
end

---Remove an item from the loot pool (called after roll is completed).
---@param itemLink string
function ObisLootAddon:RemoveFromLootPool(itemLink)
    self.lootPool[itemLink] = nil
    self:UpdateLootPopup()
end

---Choose a roll for the local player and broadcast it. Rolls at once if the item
---is being rolled, otherwise as soon as its roll starts.
---@param itemLink string
---@param selection string "mainspec"|"offspec"|"transmog"|"pass"
function ObisLootAddon:SetPreSelection(itemLink, selection)
    if not self.lootPool[itemLink] then return end
    if self.rolledItem == itemLink then
        self:Print("Du hast für dieses Item bereits gewürfelt.")
        return
    end

    local myGuid = UnitGUID("player")
    self.lootPool[itemLink].preSelections[myGuid] = selection

    -- Broadcast to raid
    self:BroadcastPreRoll(itemLink, myGuid, UnitName("player"), selection)

    -- The roll is already running: roll now. Otherwise the choice waits for it.
    if self:GetRollingItem() == itemLink then self:ExecuteAutoRoll(itemLink) end

    self:UpdatePreSelection(itemLink)
end

---Pass on every pending item the local player has not chosen anything for.
function ObisLootAddon:PassRemaining()
    local undecided = Core.FindUndecided(self.lootPool, self.currentId.items, UnitGUID("player"), self.rolledItem)
    for _, itemLink in ipairs(undecided) do self:SetPreSelection(itemLink, "pass") end
end

---Give a won item to another player, or take it back so it can be rolled again.
---@param itemLink string
---@param winner roll entry in item.gewinner
---@param player player? nil removes the winner
function ObisLootAddon:ChangeWinner(itemLink, winner, player)
    local itemData = self.currentId.items[itemLink]
    if not itemData then return end
    local previousGuid = winner.player.guid
    if player and player.guid == previousGuid then return end

    if player then
        Core.ReassignWinner(winner, player, itemData.rolls)
    else
        for i, other in ipairs(itemData.gewinner) do
            if other == winner then
                table.remove(itemData.gewinner, i)
                break
            end
        end
    end

    -- Otherwise the item counts as handed over if the player wins it again
    local stillWinner = false
    for _, other in ipairs(itemData.gewinner) do
        stillWinner = stillWinner or other.player.guid == previousGuid
    end
    if itemData.traded and not stillWinner then itemData.traded[previousGuid] = nil end

    self:SaveId()
    self:BroadcastWinners(itemLink)
    self:UpdateBossPanel(true)
end

---Execute auto-roll for the local player based on their pre-selection.
---Called when ROLL_START is received or when loot master starts a roll locally.
---@param itemLink string
function ObisLootAddon:ExecuteAutoRoll(itemLink)
    local poolEntry = self.lootPool[itemLink]
    if not poolEntry or self.rolledItem == itemLink then return end

    local myGuid = UnitGUID("player")
    local selection = poolEntry.preSelections[myGuid]
    if not selection or selection == "pass" then return end

    local max = Core.ROLL_TIERS[selection]
    if max then
        self.rolledItem = itemLink
        RandomRoll(1, max)
    end
end

---Whether a roll is running. A draw that waits for its reroll does not count.
---@return boolean
function ObisLootAddon:IsRolling()
    if not self.currentItem then return false end
    local itemData = self.currentId.items[self.currentItem]
    return not (itemData and itemData.drawCandidates)
end

---The item being rolled right now, also if another player runs the roll.
---@return string? itemLink
function ObisLootAddon:GetRollingItem()
    if self:IsRolling() then return self.currentItem end
    return self.remoteRoll
end

---Rolls in chat do not name the item, so only one roll can run at a time.
---@return boolean canStart prints a hint if not
function ObisLootAddon:CanStartRoll()
    if not self:IsRolling() then return true end
    self:Print("Es läuft noch ein Roll für " .. self.currentItem .. ". Bitte erst beenden.")
    return false
end

---Start a roll for an item from the loot pool.
---Manager-only: broadcasts ROLL_START, posts in raid chat, triggers auto-roll.
---@param itemLink string
function ObisLootAddon:StartLootRoll(itemLink)
    if not self:IsManager() then return end
    if not self.lootPool[itemLink] then return end
    if not self:CanStartRoll() then return end

    -- Entries created by an early PRE_ROLL message have no count yet
    local count = math.max(1, self.lootPool[itemLink].count)

    -- Set up item in currentId.items for roll tracking
    self.currentItem = itemLink
    self.remoteRoll, self.rolledItem = nil, nil
    self.invalidRolls = {}
    if not self.currentId.items[itemLink] then
        local isToken = self.lootPool[itemLink].isToken or false
        self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {}, isToken = isToken, bossName = self.lastBossName }
        self:AppendDropOrder(itemLink)
    else
        -- Roll only for the pending copies; earlier winners stay
        local itemData = self.currentId.items[itemLink]
        itemData.count = #itemData.gewinner + count
        itemData.rolls = {}
        if itemData.isToken == nil then itemData.isToken = self.lootPool[itemLink].isToken or false end
        itemData.rerollCandidates = itemData.drawCandidates or itemData.rerollCandidates
        itemData.drawCandidates = nil
    end

    -- Post in raid chat and local notification
    self:Print("Roll gestartet: " .. itemLink)
    if IsInRaid() then
        self:SendRaidText("Gewürfelt wird für: " .. itemLink, { ("MS: /roll %d, OS: /roll %d, TMog: /roll %d"):format(
            Core.ROLL_TIERS.mainspec, Core.ROLL_TIERS.offspec, Core.ROLL_TIERS.transmog) }, " - ")
    end

    -- Register for roll messages
    self:RegisterEvent("CHAT_MSG_SYSTEM")

    -- Broadcast ROLL_START so other clients auto-roll
    self:BroadcastRollStart(itemLink)

    -- Auto-roll for loot master's own pre-selection
    self:ExecuteAutoRoll(itemLink)

    -- Update UI
    self:UpdateRollDisplay(true)
end
