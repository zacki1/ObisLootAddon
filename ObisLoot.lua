--- ObisLoot.lua - Addon entry point, state initialization, AceDB, and minimap button.
--- This file must load before all other addon files.

_G.ObisLootAddon = LibStub("AceAddon-3.0"):NewAddon("ObisLootAddon", "AceEvent-3.0", "AceConsole-3.0", "AceComm-3.0", "AceSerializer-3.0")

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
    ObisLootAddonDB.Ids[self.currentId.id] = self.currentId
    if self.currentId.raidId then
        ObisLootAddonDB.History[self.currentId.raidId] = self.currentId
    end
end

function ObisLootAddon:GetInstanceInformation()
    local zone, zonetype, difficultyIndex, difficultyName = GetInstanceInfo()
    if zonetype ~= "raid" then return nil end
    return zone, zonetype, difficultyIndex, difficultyName
end

function ObisLootAddon:OnInitialize()
    if not ObisLootAddonDB then ObisLootAddonDB = {} end
    if not ObisLootAddonDB.Ids then ObisLootAddonDB.Ids = {} end
    if not ObisLootAddonDB.MainRoster then ObisLootAddonDB.MainRoster = {} end
    if not ObisLootAddonDB.History then ObisLootAddonDB.History = {} end
    if ObisLootAddonDB.isLootMaster == nil then ObisLootAddonDB.isLootMaster = false end
    if ObisLootAddonDB.tokenHandling == nil then ObisLootAddonDB.tokenHandling = false end
    self.currentId = ObisLootAddonDB.Ids[0] or self.currentId
    self:LoadMinimap()
    self:RegisterEvent("GROUP_ROSTER_UPDATE")
    self:RegisterEvent("CHAT_MSG_RAID")
    self:RegisterEvent("CHAT_MSG_RAID_LEADER")
    self:RegisterEvent("START_LOOT_ROLL")
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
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
        if btn == "LeftButton" then
            ObisLootAddon:ToggleMainFrame()
        elseif btn == "RightButton" then
            ObisLootAddon:ToggleRosterMainFrame()
        end
    end,
    OnTooltipShow = function(tooltip)
        if not tooltip or not tooltip.AddLine then return end
        tooltip:AddLine("ObisLootAddon\n\nLeft-Click: Open\nRight-Click: Open Settings")
    end,
})

---Check if an LDB display addon is active and will handle launcher buttons
local function HasLDBDisplay()
    local ldb = LibStub("LibDataBroker-1.1")
    local events = ldb.callbacks and ldb.callbacks.events
    local listeners = events and events["LibDataBroker_DataObjectCreated"]
    return listeners and next(listeners) ~= nil
end

function ObisLootAddon:LoadMinimap()
    self.db = LibStub("AceDB-3.0"):New("MinimapPOS", {
        profile = {
            minimap = { hide = false },
        },
    })
    MinimapButton:Register("ObisLootAddon", miniButton, self.db.profile.minimap)
    -- Delay the display check so all addons have registered their callbacks
    C_Timer.After(0, function()
        if HasLDBDisplay() then
            MinimapButton:Hide("ObisLootAddon")
        elseif not self.db.profile.minimap.hide then
            MinimapButton:Show("ObisLootAddon")
        end
    end)
end
