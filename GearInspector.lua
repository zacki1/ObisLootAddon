--- GearInspector.lua - Finds out who could use an item: inspects the equipped gear
--- of raid members and compares it with the drop. Works for players without the addon.
--- The result is only a hint for the loot master, it never blocks a roll.

local Core = ObisLootAddon.Core

local GEAR_MAX_AGE = 600    -- seconds until a player is inspected again
local INSPECT_DELAY = 1     -- pause between two inspects, the server limits them
local INSPECT_TIMEOUT = 3   -- the server does not answer every inspect
local RETRY_DELAY = 10      -- wait for players to come into range

local gear = {}             -- guid -> { time, links = { slot -> itemLink } }
local queue = {}            -- guids still to inspect
local activeGuid = nil      -- waiting for INSPECT_READY
local scheduled = nil       -- token of the next step

---Units of all current raid members. currentId.roster also has players who left.
---@return {[string]: string} units guid -> unit
local function GetRaidUnits()
    local units = {}
    for i = 1, 40 do
        local guid = GetRaidRosterInfo(i) and UnitGUID("raid" .. i)
        if guid then units[guid] = "raid" .. i end
    end
    return units
end

---@param unit string
---@return {[integer]: string} links slot -> itemLink
local function ReadGear(unit)
    local links = {}
    for slot = 1, 19 do links[slot] = GetInventoryItemLink(unit, slot) end
    return links
end

---Equipped items of a raid member, nil if not inspected yet.
---@param guid string
---@return {[integer]: string}?
function ObisLootAddon:GetGear(guid)
    if guid == UnitGUID("player") then return ReadGear("player") end
    return gear[guid] and gear[guid].links
end

-- ===================== Inspect queue =====================

local Step

local function Schedule(delay)
    local token = {}
    scheduled = token
    C_Timer.After(delay, function()
        if scheduled == token then Step() end
    end)
end

function Step()
    scheduled = nil
    if activeGuid then
        -- No answer: try again after the others
        table.insert(queue, activeGuid)
        activeGuid = nil
    end
    if #queue == 0 or not next(ObisLootAddon.lootPool) and not ObisLootAddon.currentItem then
        queue = {}
        ObisLootAddon:UnregisterEvent("INSPECT_READY")
        return
    end
    -- Do not replace the data of an inspect window the player has open
    if InspectFrame and InspectFrame:IsShown() then return Schedule(RETRY_DELAY) end

    local units = GetRaidUnits()
    for i = 1, #queue do
        local guid = table.remove(queue, 1)
        local unit = units[guid]
        if unit then  -- otherwise the player left
            if UnitIsVisible(unit) and CanInspect(unit) then
                activeGuid = guid
                NotifyInspect(unit)
                return Schedule(INSPECT_TIMEOUT)
            end
            table.insert(queue, guid)
        end
    end
    Schedule(RETRY_DELAY)
end

---Inspect all raid members whose gear is unknown or outdated.
function ObisLootAddon:InspectRaid()
    if not IsInRaid() then return end
    local queued = {}
    for _, guid in ipairs(queue) do queued[guid] = true end
    for guid in pairs(GetRaidUnits()) do
        local known = gear[guid]
        if guid ~= UnitGUID("player") and guid ~= activeGuid and not queued[guid]
            and not (known and GetTime() - known.time < GEAR_MAX_AGE) then
            table.insert(queue, guid)
        end
    end
    if #queue == 0 or activeGuid then return end
    self:RegisterEvent("INSPECT_READY")
    Schedule(0)
end

function ObisLootAddon:INSPECT_READY(_, guid)
    local unit = GetRaidUnits()[guid]
    if unit then
        gear[guid] = { time = GetTime(), links = ReadGear(unit) }
        self:StoreTokenInfo(guid, unit)
        self:RefreshCandidates()
    end
    if guid ~= activeGuid then return end
    activeGuid = nil
    if not (InspectFrame and InspectFrame:IsShown()) then ClearInspectPlayer() end
    Schedule(INSPECT_DELAY)
end

-- ===================== Who can use an item =====================

local itemLevels = {}   -- itemLink -> { level, maxLevel }
local itemClasses = {}  -- itemLink -> { classFile -> true }

---Item level now and at the end of the upgrade track.
---@param itemLink string
---@return {level: integer, maxLevel: integer}? nil while the item is not loaded
local function GetLevels(itemLink)
    if itemLevels[itemLink] then return itemLevels[itemLink] end
    local level = C_Item.GetDetailedItemLevelInfo(itemLink)
    if not level then return nil end
    local upgrade = C_Item.GetItemUpgradeInfo and C_Item.GetItemUpgradeInfo(itemLink)
    itemLevels[itemLink] = { level = level, maxLevel = math.max(level, upgrade and upgrade.maxItemLevel or 0) }
    return itemLevels[itemLink]
end

---Classes named in the tooltip ("Klassen: ..."), e.g. of set tokens.
---@param itemLink string
---@return {[string]: boolean}?
local function GetTooltipClasses(itemLink)
    local tooltip = C_TooltipInfo.GetHyperlink(itemLink)
    local prefix = ITEM_CLASSES_ALLOWED:gsub("%%s.*", "")
    for _, line in ipairs(tooltip and tooltip.lines or {}) do
        local text = (line.leftText or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if text:sub(1, #prefix) == prefix then
            local names = {}
            for name in text:sub(#prefix + 1):gmatch("[^,]+") do names[strtrim(name)] = true end
            local classes = {}
            for class in pairs(Core.CLASS_IDS) do
                if names[LOCALIZED_CLASS_NAMES_MALE[class]] or names[LOCALIZED_CLASS_NAMES_FEMALE[class]] then
                    classes[class] = true
                end
            end
            return next(classes) and classes
        end
    end
end

---Whether a class can use an item. True if the game does not tell.
---@param className string? English class name (e.g. "WARRIOR")
---@param itemLink string
---@return boolean
function ObisLootAddon:CanClassUseItem(className, itemLink)
    if not Core.CLASS_IDS[className] then return true end
    local classes = itemClasses[itemLink] or GetTooltipClasses(itemLink)
    if not classes then
        classes = {}
        for class, classId in pairs(Core.CLASS_IDS) do
            if C_Item.DoesItemContainSpec and C_Item.DoesItemContainSpec(itemLink, classId) then classes[class] = true end
        end
    end
    -- No class at all: not loaded yet, or an item without this information
    if not next(classes) then return self:IsClassEligibleForItem(className, itemLink) end
    itemClasses[itemLink] = classes
    return classes[className] == true
end

---Raid members who could use an item, without those who passed in the addon.
---@param itemLink string
---@return candidate[]
function ObisLootAddon:GetCandidates(itemLink)
    local poolEntry = self.lootPool[itemLink]
    local itemData = self.currentId.items[itemLink]

    -- After a draw only the tied players may roll
    if itemData and itemData.rerollCandidates then
        local tied = {}
        for i, roll in ipairs(itemData.rerollCandidates) do tied[i] = { guid = roll.player.guid } end
        return tied
    end

    local members = {}
    for guid, unit in pairs(GetRaidUnits()) do
        local _, class = UnitClass(unit)
        members[guid] = class
    end
    if not next(members) then  -- simulated loot outside of a raid
        for guid, player in pairs(self.currentId.roster) do members[guid] = player.class end
    end

    for guid in pairs(members) do
        if not Core.WasPresent(guid, itemData) then members[guid] = nil end
    end

    local _, _, _, equipLoc = C_Item.GetItemInfoInstant(itemLink)
    local drop = GetLevels(itemLink)
    return Core.FindCandidates(members, poolEntry and poolEntry.preSelections or {}, function(guid, class)
        if not self:CanClassUseItem(class, itemLink) then return false end
        if not Core.EQUIP_SLOTS[equipLoc] then return true end
        local links = self:GetGear(guid)
        if not links or not drop then return true, true end
        local worn = {}
        for _, slot in ipairs(Core.EQUIP_SLOTS[equipLoc]) do
            local levels = links[slot] and GetLevels(links[slot])
            if links[slot] and not levels then return true, true end
            table.insert(worn, levels)
        end
        return Core.IsPossibleUpgrade(drop, worn)
    end)
end
