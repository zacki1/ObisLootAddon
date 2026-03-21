--- LootPopup.lua - Popup UI for boss loot pre-selection.
--- Shows detected equipment/token items with MS/OS/TMog/Pass buttons
--- and expandable pre-selection lists.

local AceGUI = LibStub("AceGUI-3.0")
local Core = ObisLootAddon.Core

local PopupFrame = nil
local expandedItems = {} -- tracks which items are expanded

---Build the summary text for pre-selections (e.g. "3 MS, 1 OS")
---@param preSelections {[string]: string}
---@return string
local function BuildSummary(preSelections)
    local counts = { mainspec = 0, offspec = 0, transmog = 0, pass = 0 }
    for _, sel in pairs(preSelections) do
        if counts[sel] then
            counts[sel] = counts[sel] + 1
        end
    end
    local parts = {}
    if counts.mainspec > 0 then table.insert(parts, counts.mainspec .. " MS") end
    if counts.offspec > 0 then table.insert(parts, counts.offspec .. " OS") end
    if counts.transmog > 0 then table.insert(parts, counts.transmog .. " TMog") end
    if counts.pass > 0 then table.insert(parts, counts.pass .. " Pass") end
    if #parts == 0 then return "" end
    return table.concat(parts, ", ")
end

---Build the expanded detail text with class-colored names grouped by selection.
---@param preSelections {[string]: string}
---@return string
local function BuildDetailText(preSelections)
    local groups = { mainspec = {}, offspec = {}, transmog = {}, pass = {} }
    for guid, sel in pairs(preSelections) do
        if groups[sel] then
            local player = ObisLootAddon:GetPlayer(guid)
            if player then
                table.insert(groups[sel], player:GetColoredName())
            end
        end
    end

    local lines = {}
    if #groups.mainspec > 0 then
        table.insert(lines, "  Mainspec: " .. table.concat(groups.mainspec, ", "))
    end
    if #groups.offspec > 0 then
        table.insert(lines, "  Offspec: " .. table.concat(groups.offspec, ", "))
    end
    if #groups.transmog > 0 then
        table.insert(lines, "  Transmog: " .. table.concat(groups.transmog, ", "))
    end
    if #groups.pass > 0 then
        table.insert(lines, "  Pass: " .. table.concat(groups.pass, ", "))
    end
    return table.concat(lines, "\n")
end

---Create a selection button (MS/OS/TMog/Pass) for an item.
---@param itemLink string
---@param selection string
---@param label string
---@param currentSelection string?
---@return AceGUIButton
local function CreateSelectionButton(itemLink, selection, label, currentSelection)
    local btn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    btn:SetRelativeWidth(0.1)

    if currentSelection == selection then
        btn:SetText("|cff00ff00" .. label .. "|r")
    else
        btn:SetText(label)
    end

    btn:SetCallback("OnClick", function()
        ObisLootAddon:SetPreSelection(itemLink, selection)
    end)
    return btn
end

---Create a single item row for the popup.
---@param itemLink string
---@param poolEntry lootPoolEntry
---@return AceGUISimpleGroup
local function CreateItemRow(itemLink, poolEntry)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    local isManager = ObisLootAddon:IsManager()

    -- Item icon and label
    local item = Item:CreateFromItemLink(itemLink)
    local itemText = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    itemText:SetRelativeWidth(0.25)
    itemText:SetImage(item:GetItemIcon() --[[@as number]])
    itemText:SetText(itemLink .. (poolEntry.count > 1 and " x" .. poolEntry.count or ""))
    itemText:SetCallback("OnEnter", function()
---@diagnostic disable-next-line: invisible
        GameTooltip:SetOwner(itemText.frame, "ANCHOR_TOP")
        GameTooltip:SetHyperlink(itemLink)
        GameTooltip:Show()
    end)
    itemText:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    group:AddChild(itemText)

    -- Selection buttons
    local myGuid = UnitGUID("player")
    local currentSel = poolEntry.preSelections[myGuid]

    group:AddChild(CreateSelectionButton(itemLink, "mainspec", "MS", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "offspec", "OS", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "transmog", "TMog", currentSel))
    group:AddChild(CreateSelectionButton(itemLink, "pass", "Pass", currentSel))

    -- Summary label
    local summary = AceGUI:Create("Label") --[[@as AceGUILabel]]
    summary:SetRelativeWidth(isManager and 0.12 or 0.22)
    summary:SetText(BuildSummary(poolEntry.preSelections))
    group:AddChild(summary)

    -- Roll starten button (manager only, always visible)
    if isManager then
        local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
        rollBtn:SetRelativeWidth(0.15)
        rollBtn:SetText("Roll")
        rollBtn:SetCallback("OnClick", function()
            ObisLootAddon:StartLootRoll(itemLink)
        end)
        group:AddChild(rollBtn)
    end

    -- Expand/collapse button
    local isExpanded = expandedItems[itemLink]
    local expandBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.08)
    expandBtn:SetText(isExpanded and "▲" or "▼")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        ObisLootAddon:UpdateLootPopup()
    end)
    group:AddChild(expandBtn)

    -- Expanded detail section
    if isExpanded then
        -- Pre-selection detail list
        local detailText = BuildDetailText(poolEntry.preSelections)
        if detailText ~= "" then
            local detail = AceGUI:Create("Label") --[[@as AceGUILabel]]
            detail:SetFullWidth(true)
            detail:SetText(detailText)
            group:AddChild(detail)
        end
    end

    return group
end

---Update or create the loot popup window.
function ObisLootAddon:UpdateLootPopup()
    -- If loot pool is empty, close popup
    if not next(self.lootPool) then
        if PopupFrame then
            PopupFrame:Release()
            PopupFrame = nil
        end
        return
    end

    -- Create frame if needed
    if not PopupFrame then
        PopupFrame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
        PopupFrame:SetTitle("Boss Loot")
        PopupFrame:SetWidth(550)
        PopupFrame:SetHeight(350)
        PopupFrame:SetLayout("Fill")
        PopupFrame:SetCallback("OnClose", function(widget)
            AceGUI:Release(widget)
            PopupFrame = nil
        end)
---@diagnostic disable-next-line: invisible
        PopupFrame.statustext:GetParent():Hide()
    end

    -- Clear and rebuild content
    PopupFrame:ReleaseChildren()

    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    for itemLink, poolEntry in pairs(self.lootPool) do
        scroll:AddChild(CreateItemRow(itemLink, poolEntry))

        -- Separator between items
        local sep = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
        sep:SetFullWidth(true)
        scroll:AddChild(sep)
    end

    PopupFrame:AddChild(scroll)
end

---Toggle the loot popup visibility.
function ObisLootAddon:ToggleLootPopup()
    if PopupFrame and PopupFrame:IsShown() then
        PopupFrame:Release()
        PopupFrame = nil
    else
        self:UpdateLootPopup()
    end
end
