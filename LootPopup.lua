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
    return Core.BuildPreRollSummary(preSelections)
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
    local countText = poolEntry.count > 1 and " x" .. poolEntry.count or ""
    local tokenTag = poolEntry.isToken and " |cffffff00[Set]|r" or ""
    itemText:SetText(itemLink .. countText .. tokenTag)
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

    -- Check eligibility for tokens: disable MS/OS if player can't equip
    local eligible = true
    if poolEntry.isToken and ObisLootCharDB.tokenHandling then
        eligible = IsEquippableItem(itemLink)
    end

    local msBtn = CreateSelectionButton(itemLink, "mainspec", "MS", currentSel)
    local osBtn = CreateSelectionButton(itemLink, "offspec", "OS", currentSel)
    if not eligible then
        msBtn:SetDisabled(true)
        osBtn:SetDisabled(true)
    end
    group:AddChild(msBtn)
    group:AddChild(osBtn)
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

        -- Token info: show set piece counts per player
        if poolEntry.isToken and poolEntry.tokenInfo and next(poolEntry.tokenInfo) then
            local tokenLines = {}
            for guid, info in pairs(poolEntry.tokenInfo) do
                local player = ObisLootAddon:GetPlayer(guid)
                if player then
                    local name = player:GetColoredName()
                    if info.eligible then
                        local suffix = ""
                        if ObisLootAddon:HasSetBonusPriority(info.setPieces) then
                            suffix = " |cff00ff00(Bonus!)|r"
                        end
                        table.insert(tokenLines, "  " .. name .. ": " .. info.setPieces .. " Set-Teile" .. suffix)
                    else
                        table.insert(tokenLines, "  " .. name .. ": |cff888888nicht nutzbar|r")
                    end
                end
            end
            if #tokenLines > 0 then
                local tokenDetail = AceGUI:Create("Label") --[[@as AceGUILabel]]
                tokenDetail:SetFullWidth(true)
                tokenDetail:SetText("Set-Info:\n" .. table.concat(tokenLines, "\n"))
                group:AddChild(tokenDetail)
            end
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

        -- AceGUI Frame drag-resize updates native frame dimensions (via anchors)
        -- but never calls SetWidth/DoLayout, leaving scroll content.width stale.
        -- Debounce a full layout cascade to once per frame after resize.
        local layoutPending = false
---@diagnostic disable-next-line: invisible
        PopupFrame.frame:HookScript("OnSizeChanged", function()
            if not layoutPending then
                layoutPending = true
                C_Timer.After(0, function()
                    layoutPending = false
                    if PopupFrame then
---@diagnostic disable-next-line: undefined-field
                        PopupFrame:DoLayout()
---@diagnostic disable-next-line: invisible
                        local child = PopupFrame.children and PopupFrame.children[1]
---@diagnostic disable-next-line: undefined-field
                        if child and child.DoLayout then child:DoLayout() end
                    end
                end)
            end
        end)
    end

    -- Clear and rebuild content
    PopupFrame:ReleaseChildren()

    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("Flow")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    local itemOrder = self.currentId.dropOrder and #self.currentId.dropOrder > 0 and self.currentId.dropOrder
    local lastBoss = false

    local function addPoolItem(itemLink)
        local poolEntry = self.lootPool[itemLink]
        if not poolEntry then return end

        -- Boss heading
        local itemData = self.currentId.items[itemLink]
        local boss = itemData and itemData.bossName
        if boss ~= lastBoss and lastBoss ~= false then
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss or "")
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        elseif boss and lastBoss == false then
            local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            heading:SetText(boss)
            heading:SetFullWidth(true)
            scroll:AddChild(heading)
        end
        lastBoss = boss

        scroll:AddChild(CreateItemRow(itemLink, poolEntry))
    end

    if itemOrder then
        for _, itemLink in ipairs(itemOrder) do
            addPoolItem(itemLink)
        end
    else
        for itemLink, _ in pairs(self.lootPool) do
            addPoolItem(itemLink)
        end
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
