--- TokenManager.lua - Set token detection, class eligibility, and set piece counting.
--- Identifies tier set items via tooltip scanning, inspects raid members for
--- equipped set pieces, and determines set bonus priority.
--- Works regardless of whether raid members have the addon installed.

local inspectQueue = {}
local inspectActive = false
local pendingSetName = nil
local pendingItemLink = nil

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
---For non-"player" units, requires prior NotifyInspect + INSPECT_READY.
---Only counts items from the current expansion (level-appropriate).
---@param unit string Unit token (e.g. "player", "raid1")
---@param setName string
---@return integer
function ObisLootAddon:CountEquippedSetPieces(unit, setName)
    local playerLevel = UnitLevel(unit)
    local count = 0
    for slot = 1, 19 do
        local link = GetInventoryItemLink(unit, slot)
        if link then
            local isSet, name = self:IsSetItem(link)
            if isSet and name == setName then
                local _, _, _, _, reqLevel = GetItemInfo(link)
                if not reqLevel or reqLevel >= playerLevel - 10 then
                    count = count + 1
                end
            end
        end
    end
    return count
end

---Start inspecting all raid members to gather set piece data for a token.
---Called by the loot master when a set token is detected.
---@param itemLink string
---@param setName string
function ObisLootAddon:InspectRaidForToken(itemLink, setName)
    if not IsInRaid() then return end

    pendingItemLink = itemLink
    pendingSetName = setName
    inspectQueue = {}

    -- Build inspection queue from raid roster
    for i = 1, 40 do
        local name = GetRaidRosterInfo(i)
        if name then
            local unit = "raid" .. i
            local guid = UnitGUID(unit)
            if guid and guid ~= UnitGUID("player") then
                -- Only queue members we haven't got data for yet
                local poolEntry = self.lootPool[itemLink]
                if not poolEntry or not poolEntry.tokenInfo or not poolEntry.tokenInfo[guid] then
                    table.insert(inspectQueue, unit)
                end
            end
        end
    end

    -- Add own data immediately (no inspection needed)
    self:StoreTokenInfoForUnit("player", itemLink, setName)

    -- Start processing the queue
    self:RegisterEvent("INSPECT_READY")
    self:ProcessInspectQueue()
end

---Process the next unit in the inspection queue.
function ObisLootAddon:ProcessInspectQueue()
    if #inspectQueue == 0 then
        inspectActive = false
        self:UnregisterEvent("INSPECT_READY")
        return
    end

    local unit = table.remove(inspectQueue, 1)
    if UnitIsVisible(unit) and CanInspect(unit) then
        inspectActive = true
        NotifyInspect(unit)
    else
        -- Unit not in range — mark as unknown, try next
        local guid = UnitGUID(unit)
        if guid and pendingItemLink then
            local poolEntry = self.lootPool[pendingItemLink]
            if poolEntry then
                if not poolEntry.tokenInfo then poolEntry.tokenInfo = {} end
                poolEntry.tokenInfo[guid] = {
                    eligible = false,
                    setPieces = 0,
                    outOfRange = true,
                }
            end
        end
        self:ProcessInspectQueue()
    end
end

---Handle INSPECT_READY: read the inspected unit's gear and store set piece data.
function ObisLootAddon:INSPECT_READY(_, inspectedGuid)
    if not inspectActive or not pendingItemLink or not pendingSetName then return end

    -- Find the unit token for this GUID
    local unit = nil
    for i = 1, 40 do
        if UnitGUID("raid" .. i) == inspectedGuid then
            unit = "raid" .. i
            break
        end
    end

    if unit then
        self:StoreTokenInfoForUnit(unit, pendingItemLink, pendingSetName)
        self:UpdateLootPopup()
    end

    -- Continue with next in queue
    self:ProcessInspectQueue()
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
        eligible = self:IsClassEligibleForItem(className, itemLink)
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

    local ARMOR_CLASSES = {
        -- Plate
        WARRIOR     = "Plate",
        PALADIN     = "Plate",
        DEATHKNIGHT = "Plate",
        -- Mail
        HUNTER      = "Mail",
        SHAMAN      = "Mail",
        EVOKER      = "Mail",
        -- Leather
        ROGUE       = "Leather",
        DRUID       = "Leather",
        MONK        = "Leather",
        DEMONHUNTER = "Leather",
        -- Cloth
        MAGE        = "Cloth",
        WARLOCK     = "Cloth",
        PRIEST      = "Cloth",
    }

    local classArmor = ARMOR_CLASSES[className]
    if not classArmor then return true end

    -- Check if item subtype contains the armor type
    -- itemSubType is localized, so compare against known patterns
    -- In German: "Platte", "Kette", "Leder", "Stoff"
    -- In English: "Plate", "Mail", "Leather", "Cloth"
    local armorPatterns = {
        Plate   = { "Plate", "Platte" },
        Mail    = { "Mail", "Kette" },
        Leather = { "Leather", "Leder" },
        Cloth   = { "Cloth", "Stoff" },
    }

    local patterns = armorPatterns[classArmor]
    if not patterns then return true end

    for _, pattern in ipairs(patterns) do
        if itemSubType == pattern then
            return true
        end
    end

    -- If the item isn't any known armor type (e.g. trinket, ring), it's for everyone
    for _, armorGroup in pairs(armorPatterns) do
        for _, pattern in ipairs(armorGroup) do
            if itemSubType == pattern then
                return false -- It IS an armor type, just not this class's
            end
        end
    end

    return true -- Not an armor-type item (trinket, ring, etc.)
end

---Get the set bonus priority for a player based on their current set pieces.
---Players with 1 or 3 pieces get priority (completing 2pc or 4pc).
---@param currentPieces integer
---@return boolean hasPriority
function ObisLootAddon:HasSetBonusPriority(currentPieces)
    return currentPieces == 1 or currentPieces == 3
end
