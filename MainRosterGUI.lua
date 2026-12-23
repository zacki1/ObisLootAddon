--- MainRosterGUI.lua - Roster management popup (main/alt designation).
--- Restyled with dark backdrop and class-colored names.

local AceGUI = LibStub("AceGUI-3.0")
local RosterMainFrame = ObisLootAddon.Interface.RosterMainFrame
local Core = ObisLootAddon.Core
local UI = ObisLootAddon.UIHelpers

local function ChangeRosterPlayer(widget, _, value)
    local player = widget:GetUserData("player")
    ObisLootAddonDB.MainRoster[player.guid].isMain = value
end

local function GetSortedRoster(presentOnly)
    local sortedList = {}
    for _, player in pairs(ObisLootAddonDB.MainRoster) do
        if not presentOnly or ObisLootAddon.currentId.roster[player.guid] then
            table.insert(sortedList, player)
        end
    end

    table.sort(sortedList, Core.SortRoster)

    return sortedList
end

---@param player player
---@return AceGUISimpleGroup
local function CreatePlayerGroup(player)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetLayout("Flow")
    group:SetWidth(200)
    local checkbox = AceGUI:Create("CheckBox") --[[@as AceGUICheckBox]]
    checkbox:SetLabel(player:GetColoredName())
    checkbox:SetUserData("player", player)
    checkbox:SetCallback("OnValueChanged", ChangeRosterPlayer)
    checkbox:SetValue(player.isMain)
    group:AddChild(checkbox)
    return group
end


local function PopulateScroll(scroll, presentOnly)
    scroll:ReleaseChildren()
    for _, player in pairs(GetSortedRoster(presentOnly)) do
        player = ObisLootAddon:GetPlayer(player.guid)
        scroll:AddChild(CreatePlayerGroup(player))
    end
end

function ObisLootAddon:CreateRosterMainFrame()
    local frame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
    frame:SetLayout("List")
    frame:SetTitle("Mains")
    frame:SetStatusText("")
---@diagnostic disable-next-line: invisible
    frame.statustext:GetParent():Hide()
    frame:SetCallback("OnClose", function (widget) AceGUI:Release(widget) end)

    -- Apply dark backdrop
---@diagnostic disable-next-line: invisible
    UI.ApplyDarkBackdrop(frame.frame)
    UI.DeferLayoutOnResize(frame)

    local filterBar = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    filterBar:SetLayout("Flow")
    filterBar:SetFullWidth(true)
    local filterCheck = AceGUI:Create("CheckBox") --[[@as AceGUICheckBox]]
    filterCheck:SetLabel("Nur aktuelle Raid-Mitglieder")
    filterCheck:SetValue(false)
    filterBar:AddChild(filterCheck)
    frame:AddChild(filterBar)

    local scroll = AceGUI:Create("ScrollFrame")--[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)
    PopulateScroll(scroll, false)

    filterCheck:SetCallback("OnValueChanged", function(_, _, value)
        PopulateScroll(scroll, value)
    end)

    frame:AddChild(scroll)
    return frame
end

function ObisLootAddon:ToggleRosterMainFrame()
    if not RosterMainFrame or not RosterMainFrame:IsShown() then
        RosterMainFrame = ObisLootAddon:CreateRosterMainFrame()
    else
        RosterMainFrame:Release()
    end
end
