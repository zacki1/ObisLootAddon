--- ObisLoot.lua - Addon entry point, state initialization, AceDB, and minimap button.
--- This file must load before all other addon files.

_G.ObisLootAddon = LibStub("AceAddon-3.0"):NewAddon("ObisLootAddon", "AceEvent-3.0", "AceConsole-3.0", "AceComm-3.0",
"AceSerializer-3.0")

ObisLootAddon.Interface = {}
---@class player
ObisLootAddon.Player = {}

-- Addon state
---@type id
ObisLootAddon.currentId = {
    id = 0,
    items = {},
    rerollArchive = {},
    roster = {},
    dropOrder = {},
}

---@class item
ObisLootAddon.currentItem = nil

-- Archive for reroll data
ObisLootAddon.rerollArchive = {}

-- Loot pool: pre-roll selections per detected item (ephemeral, not persisted)
---@type lootPool
ObisLootAddon.lootPool = {}

-- German locale roll pattern
ObisLootAddon.ROLL_PATTERN = "(.+) würfelt. Ergebnis: (%d+) %(1%-(%d+)%)"

function ObisLootAddon:SaveId()
    ObisLootCharDB.Ids[self.currentId.id] = self.currentId
    if self.currentId.raidId then
        ObisLootCharDB.History[self.currentId.raidId] = self.currentId
    end
end

function ObisLootAddon:GetInstanceInformation()
    local zone, zonetype, difficultyIndex, difficultyName = GetInstanceInfo()
    if zonetype ~= "raid" then return nil end
    return zone, zonetype, difficultyIndex, difficultyName
end

function ObisLootAddon:OnInitialize()
    -- Account-wide DB (MainRoster only)
    if not ObisLootAddonDB then ObisLootAddonDB = {} end
    if not ObisLootAddonDB.MainRoster then ObisLootAddonDB.MainRoster = {} end

    -- Per-character DB
    if not ObisLootCharDB then ObisLootCharDB = {} end
    if not ObisLootCharDB.Ids then ObisLootCharDB.Ids = {} end
    if not ObisLootCharDB.History then ObisLootCharDB.History = {} end
    if ObisLootCharDB.isLootMaster == nil then ObisLootCharDB.isLootMaster = false end
    if ObisLootCharDB.tokenHandling == nil then ObisLootCharDB.tokenHandling = false end
    if ObisLootCharDB.autoPass == nil then ObisLootCharDB.autoPass = false end

    -- Migrate legacy data from account-wide DB to per-character DB
    if ObisLootAddonDB.Ids then
        for k, v in pairs(ObisLootAddonDB.Ids) do
            if not ObisLootCharDB.Ids[k] then ObisLootCharDB.Ids[k] = v end
        end
        ObisLootAddonDB.Ids = nil
    end
    if ObisLootAddonDB.History then
        for k, v in pairs(ObisLootAddonDB.History) do
            if not ObisLootCharDB.History[k] then ObisLootCharDB.History[k] = v end
        end
        ObisLootAddonDB.History = nil
    end
    if ObisLootAddonDB.isLootMaster ~= nil then
        ObisLootCharDB.isLootMaster = ObisLootAddonDB.isLootMaster
        ObisLootAddonDB.isLootMaster = nil
    end
    if ObisLootAddonDB.tokenHandling ~= nil then
        ObisLootCharDB.tokenHandling = ObisLootAddonDB.tokenHandling
        ObisLootAddonDB.tokenHandling = nil
    end

    self.currentId = ObisLootCharDB.Ids[0] or self.currentId
    -- SavedVariables store Ids[0] and its History entry as separate copies
    if self.currentId.raidId then
        ObisLootCharDB.History[self.currentId.raidId] = self.currentId
    end
    self.Core.PruneHistory(ObisLootCharDB.History, self.Core.HISTORY_WEEKS, self.currentId.raidId)
    self.lastBossName = nil
    self:LoadMinimap()
    self:RegisterEvent("GROUP_ROSTER_UPDATE")
    self:RegisterEvent("CHAT_MSG_RAID")
    self:RegisterEvent("CHAT_MSG_RAID_LEADER")
    self:RegisterEvent("START_LOOT_ROLL")
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self:RegisterEvent("ENCOUNTER_START")
    self:RegisterEvent("ENCOUNTER_END")
    self:RegisterEvent("TRADE_SHOW")
    self:RegisterEvent("UI_INFO_MESSAGE")
    self:RegisterEvent("TRADE_CLOSED")
    self:RegisterSync()
end

-- Minimap button (previously Settings.lua)
local MinimapButton = LibStub("LibDBIcon-1.0", true)
local miniButton = LibStub("LibDataBroker-1.1"):NewDataObject("ObisLootAddon", {
    type = "launcher",
    text = "Obis Loot Addon",
    icon = "Interface\\AddOns\\ObisLootAddon\\minimap.tga",
    OnClick = function(self, btn)
        if btn == "LeftButton" and IsShiftKeyDown() then
            ObisLootAddon:ToggleSettings()
        elseif btn == "LeftButton" then
            ObisLootAddon:ToggleMainFrame()
        elseif btn == "RightButton" then
            ObisLootAddon:ToggleRosterMainFrame()
        end
    end,
    OnTooltipShow = function(tooltip)
        if not tooltip or not tooltip.AddLine then return end
        -- One call per line: the tooltip does not get wide enough for line breaks
        tooltip:AddLine("ObisLootAddon")
        tooltip:AddLine("Linksklick: Loot anzeigen", 1, 1, 1)
        tooltip:AddLine("Umschalt-Linksklick: Einstellungen", 1, 1, 1)
        tooltip:AddLine("Rechtsklick: Mains und Twinks", 1, 1, 1)
    end,
})

function ObisLootAddon:LoadMinimap()
    -- LibDBIcon stores the button position in this table
    if not ObisLootAddonDB.minimap then ObisLootAddonDB.minimap = { hide = false } end
    MinimapButton:Register("ObisLootAddon", miniButton, ObisLootAddonDB.minimap)
end
