--- MainRosterGUI.lua - Roster management popup (main/alt designation).
--- Restyled with dark backdrop and class-colored names.

local AceGUI = LibStub("AceGUI-3.0")
local RosterMainFrame = ObisLootAddon.Interface.RosterMainFrame
local Core = ObisLootAddon.Core
local UI = ObisLootAddon.UIHelpers

local ROSTER_SIZE = { width = 480, height = 400, minWidth = 400, minHeight = 200 }

local function ChangeRosterPlayer(widget, _, value)
    local player = widget:GetUserData("player")
    ObisLootAddonDB.MainRoster[player.guid].isMain = value
end

local function GetSortedRoster(presentOnly, search)
    local sortedList = {}
    search = strtrim(search or ""):lower()
    for _, player in pairs(ObisLootAddonDB.MainRoster) do
        local matches = search == "" or (player.name or ""):lower():find(search, 1, true)
        if matches and (not presentOnly or ObisLootAddon.currentId.roster[player.guid]) then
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


local function PopulateScroll(scroll, presentOnly, search)
    scroll:ReleaseChildren()
    scroll:PauseLayout()  -- lay out once instead of once per player
    for _, player in ipairs(GetSortedRoster(presentOnly, search)) do
        player = ObisLootAddon:GetPlayer(player.guid)
        scroll:AddChild(CreatePlayerGroup(player))
    end
    scroll:ResumeLayout()
    scroll:DoLayout()
end

function ObisLootAddon:CreateRosterMainFrame()
    local frame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
    frame:SetLayout("List")
    frame:SetTitle("Mains und Twinks")
    frame:SetStatusText("")
---@diagnostic disable-next-line: invisible
    frame.statustext:GetParent():Hide()
    frame:SetCallback("OnClose", function(widget)
        AceGUI:Release(widget)
        RosterMainFrame = nil  -- AceGUI reuses the frame, possibly for another window
    end)
    UI.SetupWindow(frame, "ObisLootAddonRoster", ROSTER_SIZE)

    -- Apply dark backdrop
---@diagnostic disable-next-line: invisible
    UI.ApplyDarkBackdrop(frame.frame)
    UI.DeferLayoutOnResize(frame)

    local filterBar = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    filterBar:SetLayout("Flow")
    filterBar:SetFullWidth(true)
    local hint = AceGUI:Create("Label") --[[@as AceGUILabel]]
    hint:SetFullWidth(true)
    hint:SetText(UI.Colorize("Haken = Main, kein Haken = Twink. Mains haben beim Würfeln Vorrang.", UI.Colors.TextDim))
    filterBar:AddChild(hint)
    local searchBox = AceGUI:Create("EditBox") --[[@as AceGUIEditBox]]
    searchBox:SetLabel("Suche")
    searchBox:DisableButton(true)
    searchBox:SetRelativeWidth(0.45)
    filterBar:AddChild(searchBox)
    local filterCheck = AceGUI:Create("CheckBox") --[[@as AceGUICheckBox]]
    filterCheck:SetLabel("Nur aktuelle Raid-Mitglieder")
    filterCheck:SetValue(false)
    filterCheck:SetRelativeWidth(0.54)
    filterBar:AddChild(filterCheck)
    frame:AddChild(filterBar)

    local scroll = AceGUI:Create("ScrollFrame")--[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    local function refresh()
        PopulateScroll(scroll, filterCheck:GetValue(), searchBox:GetText())
    end
    filterCheck:SetCallback("OnValueChanged", refresh)
    searchBox:SetCallback("OnTextChanged", refresh)

    frame:AddChild(scroll)
    refresh()
    return frame
end

function ObisLootAddon:ToggleRosterMainFrame()
    if not RosterMainFrame or not RosterMainFrame:IsShown() then
        RosterMainFrame = ObisLootAddon:CreateRosterMainFrame()
    else
        RosterMainFrame:Release()
    end
end
