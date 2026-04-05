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
