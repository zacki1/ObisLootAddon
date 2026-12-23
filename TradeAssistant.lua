--- TradeAssistant.lua - Trade automation: range check, initiate trade, place items, track status.
--- Supports multi-item trades (up to 6 items per trade window).
--- Does NOT auto-accept trades (protected API).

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
            -- Locked items are already on the cursor or in the trade window
            if info and info.hyperlink == itemLink and not info.isLocked then
                return bag, slot
            end
        end
    end
    return nil, nil
end

---Check if a player is in trade range by name.
---Always false in combat: CheckInteractDistance is protected there.
---@param playerName string
---@return boolean
function ObisLootAddon:IsInTradeRange(playerName)
    if InCombatLockdown() then return false end
    local unit = GetUnitTokenByName(playerName)
    if not unit then return false end
    return CheckInteractDistance(unit, 2) and true or false
end

---Find all untraded items won by a specific player.
---@param winnerName string?
---@param winnerGuid string? used instead of the name
---@return pendingTradeEntry[]
function ObisLootAddon:GetUntradedItemsForWinner(winnerName, winnerGuid)
    local result = {}
    for groupKey, itemData in pairs(self.currentId.items) do
        if itemData.gewinner then
            for _, winner in ipairs(itemData.gewinner) do
                if winnerGuid and winner.player.guid == winnerGuid
                    or not winnerGuid and winner.player.name == winnerName then
                    if not self:IsTraded(groupKey, winner.player.guid, winner) then
                        table.insert(result, {
                            groupKey    = groupKey,
                            variantLink = winner.variantLink or groupKey,
                            winnerGuid  = winner.player.guid,
                            winner      = winner,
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

    if InCombatLockdown() then
        self:Print("Handeln ist im Kampf nicht möglich.")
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
        winnerGuid = UnitGUID(unit),
        items = items,
    }

    -- If trade window already open with same person, just place items
    if TradeFrame and TradeFrame:IsShown() then
        self:TRADE_SHOW()
        return
    end

    InitiateTrade(unit)
end

---Place all pending trade items into sequential trade window slots.
function ObisLootAddon:PlaceTradeItem()
    if not self.pendingTrades then return end

    local tradeSlot = 0
    for _, entry in ipairs(self.pendingTrades.items) do
        local bag, slot = self:FindItemInBags(entry.variantLink)
        if bag and slot then
            C_Container.PickupContainerItem(bag, slot)
            tradeSlot = tradeSlot + 1
            ClickTradeButton(tradeSlot)
            entry.placed = true
            self:Print("Slot " .. tradeSlot .. ": " .. entry.variantLink)
        else
            self:Print("Nicht gefunden: " .. entry.variantLink)
        end
    end
end

---Mark an item as traded to a specific winner
---@param itemLink string  -- group key in currentId.items
---@param winnerGuid string
---@param winner roll? The exact winner entry, needed if a player won several copies
function ObisLootAddon:MarkAsTraded(itemLink, winnerGuid, winner)
    local itemData = self.currentId.items[itemLink]
    if not itemData then return end

    if not itemData.traded then itemData.traded = {} end
    itemData.traded[winnerGuid] = date("%Y-%m-%d %H:%M")
    if winner then winner.traded = itemData.traded[winnerGuid] end
    self:SaveId()
    self:BroadcastWinners(itemLink)
    self:Print("Handel abgeschlossen für " .. itemLink)
end

---Check if an item has been traded to a winner
---@param itemLink string
---@param winnerGuid string
---@param winner roll? The exact winner entry, needed if a player won several copies
---@return boolean
function ObisLootAddon:IsTraded(itemLink, winnerGuid, winner)
    local itemData = self.currentId.items[itemLink]
    if not itemData or not itemData.traded then return false end
    if winner then
        -- The per-player date is ambiguous once a copy has its own flag
        for _, other in ipairs(itemData.gewinner) do
            if other.player.guid == winnerGuid and other.traded then return winner.traded ~= nil end
        end
    end
    return itemData.traded[winnerGuid] ~= nil
end

---Items for a winner who opened the trade window themselves. Only the loot master
---has the raid loot, for others an own item could be placed by mistake.
---@return table? pendingTrades
function ObisLootAddon:PrepareTradeForPartner()
    if not ObisLootCharDB.isLootMaster or InCombatLockdown() then return nil end
    local guid = UnitGUID("NPC")
    if not guid then return nil end
    local items = {}
    for _, entry in ipairs(self:GetUntradedItemsForWinner(nil, guid)) do
        if #items < 6 and self:FindItemInBags(entry.variantLink) then table.insert(items, entry) end
    end
    if #items == 0 then return nil end
    return { winnerName = UnitName("NPC"), winnerGuid = guid, items = items }
end

-- Trade events
function ObisLootAddon:TRADE_SHOW()
    local pending = self.pendingTrades
    if pending and UnitGUID("NPC") ~= pending.winnerGuid then
        self:Print("Trade-Fenster ist mit " .. (UnitName("NPC") or "?") .. " offen, nicht " .. pending.winnerName)
        pending = nil
    end
    self.pendingTrades = pending or self:PrepareTradeForPartner()
    self:PlaceTradeItem()
end

---Track successful trade completion via system message.
---Marks only items that were actually placed in the window.
function ObisLootAddon:UI_INFO_MESSAGE(_, _, msg)
    ---@diagnostic disable-next-line: undefined-global
    if msg == ERR_TRADE_COMPLETE and self.pendingTrades then
        for _, entry in ipairs(self.pendingTrades.items) do
            if entry.placed then
                self:MarkAsTraded(entry.groupKey, entry.winnerGuid, entry.winner)
            end
        end
    end
end

function ObisLootAddon:TRADE_CLOSED()
    self.pendingTrades = nil
end
