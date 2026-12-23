--- TokenManager.lua - Set token detection, class eligibility, and set piece counting.
--- Identifies tier set items via tooltip scanning, inspects raid members for
--- equipped set pieces, and determines set bonus priority.
--- Works regardless of whether raid members have the addon installed.

---Check if an item is part of a tier set by scanning its tooltip.
---@param itemLink string
---@return boolean isSet, string? setName
function ObisLootAddon:IsSetItem(itemLink)
    local tooltipData = C_TooltipInfo.GetHyperlink(itemLink)
    if not tooltipData then return false, nil end

    for _, line in ipairs(tooltipData.lines) do
        if line.leftText then
            local setName = string.match(line.leftText, "^(.+) %(%d+/%d+%)$")
            if setName then
                return true, setName
            end
        end
    end
    return false, nil
end

---Count how many pieces of a specific set a unit has equipped.
---Only counts items from the current expansion (level-appropriate).
---@param unit string Unit token (e.g. "player", "raid1")
---@param setName string
---@return integer
function ObisLootAddon:CountEquippedSetPieces(unit, setName)
    local playerLevel = UnitLevel(unit)
    local count = 0
    for _, link in pairs(self:GetGear(UnitGUID(unit)) or {}) do
        local isSet, name = self:IsSetItem(link)
        if isSet and name == setName then
            local _, _, _, _, reqLevel = GetItemInfo(link)
            if not reqLevel or reqLevel >= playerLevel - 10 then
                count = count + 1
            end
        end
    end
    return count
end

---Collect set piece data of all raid members for a token. Members who are not
---inspected yet follow in StoreTokenInfo.
---@param itemLink string
---@param setName string
function ObisLootAddon:InspectRaidForToken(itemLink, setName)
    if not IsInRaid() then return end
    self:StoreTokenInfoForUnit("player", itemLink, setName)
    for i = 1, 40 do
        local guid = GetRaidRosterInfo(i) and UnitGUID("raid" .. i)
        if guid and guid ~= UnitGUID("player") and self:GetGear(guid) then
            self:StoreTokenInfoForUnit("raid" .. i, itemLink, setName)
        end
    end
    self:InspectRaid()
end

---Store the data of a freshly inspected raid member for all pending tokens.
---@param guid string
---@param unit string
function ObisLootAddon:StoreTokenInfo(guid, unit)
    if guid == UnitGUID("player") then return end
    for itemLink, poolEntry in pairs(self.lootPool) do
        if poolEntry.isToken and poolEntry.setName then
            self:StoreTokenInfoForUnit(unit, itemLink, poolEntry.setName)
        end
    end
end

---Read a unit's gear and store eligibility + set piece count for a token.
---@param unit string
---@param itemLink string
---@param setName string
function ObisLootAddon:StoreTokenInfoForUnit(unit, itemLink, setName)
    local guid = UnitGUID(unit)
    if not guid then return end

    local poolEntry = self.lootPool[itemLink]
    if not poolEntry then return end

    if not poolEntry.tokenInfo then poolEntry.tokenInfo = {} end

    local eligible = true
    -- Check class eligibility: use the unit's class and IsEquippableItem for self,
    -- or armor type comparison for others
    if unit == "player" then
        eligible = IsEquippableItem(itemLink)
    else
        -- For inspected players, check if they have the right armor type
        -- by comparing their class to the item's required classes
        local _, className = UnitClass(unit)
        eligible = self:CanClassUseItem(className, itemLink)
    end

    local setPieces = 0
    if eligible then
        setPieces = self:CountEquippedSetPieces(unit, setName)
    end

    poolEntry.tokenInfo[guid] = {
        eligible = eligible,
        setPieces = setPieces,
    }
end

---Check if a class can equip an item based on armor type.
---@param className string English class name (e.g. "WARRIOR")
---@param itemLink string
---@return boolean
function ObisLootAddon:IsClassEligibleForItem(className, itemLink)
    local _, _, _, _, _, _, itemSubType = GetItemInfo(itemLink)
    if not itemSubType then return true end -- Data not loaded yet, assume eligible
    return self.Core.CheckArmorEligibility(className, itemSubType)
end

---@param currentPieces integer
---@return boolean
function ObisLootAddon:HasSetBonusPriority(currentPieces)
    return self.Core.HasSetBonusPriority(currentPieces)
end
