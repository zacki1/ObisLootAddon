--- BossLootPanel.lua - Unified boss loot panel.
--- Replaces gui.lua, liverolls.lua, and LootPopup.lua with a single panel
--- that handles pre-selection, rolling, results, and trade.

local AceGUI = LibStub("AceGUI-3.0")
local Core = ObisLootAddon.Core
local UI = ObisLootAddon.UIHelpers

-- Panel state
local PanelFrame = nil
local contentWrapper = nil    -- persistent SimpleGroup wrapper
local expandedItems = {}      -- tracks which items have expanded detail
local expandedBosses = {}     -- tracks which boss sections are expanded (history mode)
local expandedRerolls = {}    -- tracks which items show previous roll
local rangeTicker = nil       -- single ticker for all trade range checks
local tradeButtons = {}       -- {frame, winnerName, itemLink} refs for range updates
local savedScrollValue = 0
local currentScroll = nil     -- reference to active ScrollFrame widget
local userDismissedPanel = false  -- true when user closed panel while loot was active

local ROLL_ART_LIST = { "mainspec", "offspec", "transmog" }
local ROLL_ART_LABELS = { "MS", "OS", "TMog" }

-- ============================================================================
-- Range ticker (single ticker for all trade buttons)
-- ============================================================================

local function StopRangeTicker()
    if rangeTicker then
        rangeTicker:Cancel()
        rangeTicker = nil
    end
end

local function StartRangeTicker()
    if rangeTicker then return end
    rangeTicker = C_Timer.NewTicker(2, function()
        if not PanelFrame then
            StopRangeTicker()
            return
        end
        for _, entry in ipairs(tradeButtons) do
            if entry.button and entry.button.frame and entry.button.frame:IsShown() then
                local inRange = ObisLootAddon:IsInTradeRange(entry.winnerName)
                if inRange then
                    entry.button:SetText("|cff2ecc71o|r" .. " Handeln")
                else
                    entry.button:SetText("|cffe74c3co|r" .. " Handeln")
                end
            end
        end
    end)
end

-- ============================================================================
-- Frame creation & lifecycle
-- ============================================================================

local function CreatePanelFrame()
    local frame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
    frame:SetTitle("ObisLootAddon")
    frame:SetWidth(520)
    frame:SetHeight(500)
    frame:SetLayout("Fill")
    frame:SetCallback("OnClose", function(widget)
        StopRangeTicker()
        -- If loot is still active, remember the user dismissed it intentionally
        -- so subsequent updates don't reopen the panel until a new loot cycle.
        if next(ObisLootAddon.lootPool) or ObisLootAddon.currentItem then
            userDismissedPanel = true
        end
        AceGUI:Release(widget)
        PanelFrame = nil
        contentWrapper = nil
        tradeButtons = {}
    end)
---@diagnostic disable-next-line: invisible
    frame.statustext:GetParent():Hide()

    -- Apply dark backdrop
---@diagnostic disable-next-line: invisible
    UI.ApplyDarkBackdrop(frame.frame)

    -- Debounced layout on resize
    local layoutPending = false
---@diagnostic disable-next-line: invisible
    frame.frame:HookScript("OnSizeChanged", function()
        if not layoutPending then
            layoutPending = true
            C_Timer.After(0, function()
                layoutPending = false
                if PanelFrame then
---@diagnostic disable-next-line: undefined-field
                    PanelFrame:DoLayout()
---@diagnostic disable-next-line: invisible
                    local child = PanelFrame.children and PanelFrame.children[1]
---@diagnostic disable-next-line: undefined-field
                    if child and child.DoLayout then child:DoLayout() end
                end
            end)
        end
    end)

    return frame
end

-- ============================================================================
-- Item icon with quality border
-- ============================================================================

---@param parent AceGUIContainer
---@param itemLink string
---@return AceGUIInteractiveLabel
local function CreateItemLabel(parent, itemLink, extraText)
    local item = Item:CreateFromItemLink(itemLink)
    local label = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    label:SetImage(item:GetItemIcon() --[[@as number]])
    label:SetText(itemLink .. (extraText or ""))
    label:SetCallback("OnEnter", function()
---@diagnostic disable-next-line: invisible
        GameTooltip:SetOwner(label.frame, "ANCHOR_TOP")
        GameTooltip:SetHyperlink(itemLink)
        GameTooltip:Show()
    end)
    label:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    return label
end

-- ============================================================================
-- Selection buttons (MS/OS/TMog/Pass)
-- ============================================================================

local function CreateSelectionButton(itemLink, selection, labelText, currentSelection, eligible)
    local btn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    btn:SetRelativeWidth(0.10)

    local colorKey = UI.RollArtColor[selection] or "Pass"
    local c = UI.Colors[colorKey] or UI.Colors.Pass

    if currentSelection == selection then
        -- Active: filled colored
        btn:SetText("|cff" .. UI.ColorToHex(c) .. labelText .. "|r")
    else
        btn:SetText(labelText)
    end

    if eligible == false then
        btn:SetDisabled(true)
    end

    btn:SetCallback("OnClick", function()
        ObisLootAddon:SetPreSelection(itemLink, selection)
    end)
    return btn
end

-- ============================================================================
-- Build pre-selection summary badges
-- ============================================================================

local function BuildSummaryBadges(preSelections)
    local counts = { mainspec = 0, offspec = 0, transmog = 0, pass = 0 }
    for _, sel in pairs(preSelections) do
        if counts[sel] then counts[sel] = counts[sel] + 1 end
    end

    local parts = {}
    if counts.mainspec > 0 then
        table.insert(parts, UI.FormatCountBadge(counts.mainspec, "mainspec"))
    end
    if counts.offspec > 0 then
        table.insert(parts, UI.FormatCountBadge(counts.offspec, "offspec"))
    end
    if counts.transmog > 0 then
        table.insert(parts, UI.FormatCountBadge(counts.transmog, "transmog"))
    end
    return table.concat(parts, " ")
end

-- ============================================================================
-- Build expanded detail text (who selected what)
-- ============================================================================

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
        table.insert(lines, "  " .. UI.Colorize("MS: ", UI.Colors.MS) .. table.concat(groups.mainspec, ", "))
    end
    if #groups.offspec > 0 then
        table.insert(lines, "  " .. UI.Colorize("OS: ", UI.Colors.OS) .. table.concat(groups.offspec, ", "))
    end
    if #groups.transmog > 0 then
        table.insert(lines, "  " .. UI.Colorize("TMog: ", UI.Colors.TMog) .. table.concat(groups.transmog, ", "))
    end
    if #groups.pass > 0 then
        table.insert(lines, "  " .. UI.Colorize("Pass: ", UI.Colors.Pass) .. table.concat(groups.pass, ", "))
    end
    return table.concat(lines, "\n")
end

-- ============================================================================
-- Item row: PRE-SELECTION state
-- ============================================================================

local function CreatePreSelectionRow(itemLink, poolEntry)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    local isManager = ObisLootAddon:IsManager()
    local countText = poolEntry.count > 1 and (" x" .. poolEntry.count) or ""
    local tokenTag = poolEntry.isToken and " |cffffff00[Set]|r" or ""

    -- Item label
    local itemLabel = CreateItemLabel(group, itemLink, countText .. tokenTag)
    itemLabel:SetRelativeWidth(0.25)
    group:AddChild(itemLabel)

    -- Selection buttons
    local myGuid = UnitGUID("player")
    local currentSel = poolEntry.preSelections[myGuid]
    local eligible = true
    if poolEntry.isToken and ObisLootCharDB.tokenHandling then
        eligible = IsEquippableItem(itemLink)
    end

    group:AddChild(CreateSelectionButton(itemLink, "mainspec", "MS", currentSel, eligible))
    group:AddChild(CreateSelectionButton(itemLink, "offspec", "OS", currentSel, eligible))
    group:AddChild(CreateSelectionButton(itemLink, "transmog", "TMog", currentSel, nil))
    group:AddChild(CreateSelectionButton(itemLink, "pass", "Pass", currentSel, nil))

    -- Summary badges
    local summary = AceGUI:Create("Label") --[[@as AceGUILabel]]
    summary:SetRelativeWidth(isManager and 0.10 or 0.15)
    summary:SetText(BuildSummaryBadges(poolEntry.preSelections))
    group:AddChild(summary)

    -- Roll button (manager)
    if isManager then
        local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
        rollBtn:SetRelativeWidth(0.10)
        rollBtn:SetText(UI.Colorize("Roll", UI.Colors.Traded))
        rollBtn:SetCallback("OnClick", function()
            ObisLootAddon:StartLootRoll(itemLink)
        end)
        group:AddChild(rollBtn)
    end

    -- Detail container for expand/collapse (avoids full panel rebuild)
    local detailGroup = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    detailGroup:SetFullWidth(true)
    detailGroup:SetLayout("List")

    local function fillPreSelectionDetail()
        detailGroup:ReleaseChildren()
        local detailText = BuildDetailText(poolEntry.preSelections)
        if detailText ~= "" then
            local detail = AceGUI:Create("Label") --[[@as AceGUILabel]]
            detail:SetFullWidth(true)
            detail:SetText(detailText)
            detailGroup:AddChild(detail)
        end
        if poolEntry.isToken and poolEntry.tokenInfo and next(poolEntry.tokenInfo) then
            local tokenLines = {}
            for guid, info in pairs(poolEntry.tokenInfo) do
                local player = ObisLootAddon:GetPlayer(guid)
                if player then
                    local name = player:GetColoredName()
                    if info.eligible then
                        local suffix = ""
                        if ObisLootAddon:HasSetBonusPriority(info.setPieces) then
                            suffix = " |cff00ff00*Bonus!|r"
                        end
                        table.insert(tokenLines, name .. "(" .. info.setPieces .. "pc" .. suffix .. ")")
                    end
                end
            end
            if #tokenLines > 0 then
                local tokenDetail = AceGUI:Create("Label") --[[@as AceGUILabel]]
                tokenDetail:SetFullWidth(true)
                tokenDetail:SetText("  " .. UI.Colorize("Token: ", UI.Colors.Rolling) .. table.concat(tokenLines, " "))
                detailGroup:AddChild(tokenDetail)
            end
        end
    end

    -- Expand/collapse button
    local expandBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.05)
    expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
        if expandedItems[itemLink] then
            fillPreSelectionDetail()
        else
            detailGroup:ReleaseChildren()
        end
        if currentScroll then currentScroll:DoLayout() end
    end)
    group:AddChild(expandBtn)
    group:AddChild(detailGroup)

    if expandedItems[itemLink] then
        fillPreSelectionDetail()
    end

    return group
end

-- ============================================================================
-- Item row: ROLLING state (with inline scrollable rolls)
-- ============================================================================

local function CreateRollingRow(itemLink, itemData)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    -- Item label + rolling indicator
    local itemLabel = CreateItemLabel(group, itemLink)
    itemLabel:SetRelativeWidth(0.50)
    group:AddChild(itemLabel)

    local isReroll = ObisLootAddon.rerollArchive and ObisLootAddon.rerollArchive[itemLink]
    local statusLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
    statusLabel:SetRelativeWidth(0.50)
    if itemData.drawCandidates then
        statusLabel:SetText(UI.Colorize("* Unentschieden", UI.Colors.TradeOOR))
    elseif isReroll then
        statusLabel:SetText(UI.Colorize("* Reroll", UI.Colors.Rolling))
    else
        statusLabel:SetText(UI.Colorize("* Rolling...", UI.Colors.Rolling))
    end
    group:AddChild(statusLabel)

    -- Scrollable rolls area
    local rollScroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    rollScroll:SetLayout("List")
    rollScroll:SetFullWidth(true)
    rollScroll:SetHeight(200)

    local rolls = itemData.rolls or {}
    table.sort(rolls, Core.SortRolls)

    -- Count pending
    local rosterCount = 0
    for _ in pairs(ObisLootAddon.currentId.roster) do rosterCount = rosterCount + 1 end
    local rolledCount = #rolls
    local pendingCount = math.max(0, rosterCount - rolledCount)

    -- Header
    local headerLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
    headerLabel:SetFullWidth(true)
    headerLabel:SetText(UI.Colorize("LIVE ROLLS", UI.Colors.TextDim) ..
        "   " .. UI.Colorize(rolledCount .. " rolled · " .. pendingCount .. " pending", UI.Colors.TextDim))
    rollScroll:AddChild(headerLabel)

    -- Group by tier
    local tiers = {
        { key = "mainspec", label = "Mainspec", color = UI.Colors.MS },
        { key = "offspec",  label = "Offspec",  color = UI.Colors.OS },
        { key = "transmog", label = "Transmog",  color = UI.Colors.TMog },
    }

    for _, tier in ipairs(tiers) do
        local tierRolls = {}
        for _, roll in ipairs(rolls) do
            if roll.rollArt == tier.key then
                table.insert(tierRolls, roll)
            end
        end

        if #tierRolls > 0 then
            -- Tier header
            local tierHeader = AceGUI:Create("Label") --[[@as AceGUILabel]]
            tierHeader:SetFullWidth(true)
            tierHeader:SetText(UI.Colorize(tier.label, tier.color))
            rollScroll:AddChild(tierHeader)

            for _, roll in ipairs(tierRolls) do
                local rollLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
                rollLabel:SetFullWidth(true)
                local mainTag = roll.player.isMain and
                    UI.Colorize(" Main", UI.Colors.TextDim) or
                    UI.Colorize(" Alt", UI.Colors.TextDim)
                rollLabel:SetText("  " .. roll.player:GetColoredName() .. mainTag ..
                    "  " .. UI.FormatRollBadge(roll.roll, roll.rollArt))
                rollScroll:AddChild(rollLabel)
            end
        end
    end

    if #rolls == 0 then
        local waitLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
        waitLabel:SetFullWidth(true)
        waitLabel:SetText(UI.Colorize("  Waiting for rolls...", UI.Colors.TextDim))
        rollScroll:AddChild(waitLabel)
    end

    group:AddChild(rollScroll)

    -- Reroll: expandable previous roll section
    if isReroll then
        local prevData = ObisLootAddon.rerollArchive[itemLink]
        local prevRolls = prevData and prevData.rolls or {}
        local isExpanded = expandedRerolls[itemLink]

        local prevCount = #prevRolls
        local prevBtn = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
        prevBtn:SetFullWidth(true)

        local reason = ""
        if prevData and prevData.drawCandidates then
            reason = ", tie"
        end
        prevBtn:SetText((isExpanded and "  v " or "  > ") ..
            UI.Colorize("Previous roll", UI.Colors.TextDim) ..
            UI.Colorize(" (" .. prevCount .. " rolls" .. reason .. ")", UI.Colors.TextDim))
        prevBtn:SetCallback("OnClick", function()
            expandedRerolls[itemLink] = not expandedRerolls[itemLink]
            ObisLootAddon:UpdateBossPanel()
        end)
        group:AddChild(prevBtn)

        if isExpanded then
            table.sort(prevRolls, Core.SortRolls)
            for _, roll in ipairs(prevRolls) do
                local rollLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
                rollLabel:SetFullWidth(true)
                rollLabel:SetText(UI.Colorize(
                    "    " .. roll.player:GetColoredName() .. "  " ..
                    (roll.rollArt == "mainspec" and "MS" or roll.rollArt == "offspec" and "OS" or "TMog") ..
                    " " .. roll.roll,
                    UI.Colors.TextDim))
                group:AddChild(rollLabel)
            end
        end
    end

    -- Stop button (manager)
    if ObisLootAddon:IsManager() then
        local stopBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
        stopBtn:SetFullWidth(true)
        if itemData.drawCandidates then
            stopBtn:SetText(UI.Colorize("Reroll", UI.Colors.Rolling))
            stopBtn:SetCallback("OnClick", function()
                ObisLootAddon:StartReroll()
            end)
        else
            stopBtn:SetText(UI.Colorize("[X] Stop Roll", UI.Colors.TradeOOR))
            stopBtn:SetCallback("OnClick", function()
                ObisLootAddon:StopCurrentRoll()
            end)
        end
        group:AddChild(stopBtn)
    end

    return group
end

-- ============================================================================
-- Item row: RESOLVED state (collapsed)
-- ============================================================================

local function CreateResolvedRow(itemLink, winner, itemData, isCurrent, copyLabel)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    -- Item label with copy indicator for multi-drop items
    local displayLink = winner.variantLink or itemLink
    local extraText = copyLabel or ""
    if winner.variantLink and winner.variantLink ~= itemLink then
        extraText = extraText .. " *"
    end
    local itemLabel = CreateItemLabel(group, displayLink, extraText)
    itemLabel:SetRelativeWidth(0.28)
    group:AddChild(itemLabel)

    local isManager = ObisLootAddon:IsManager()
    local player = ObisLootAddon:GetPlayer(winner.player.guid, winner.player) or winner.player
    local coloredName = player.GetColoredName and player:GetColoredName() or player.name or "Unbekannt"

    if isManager and isCurrent then
        -- Editable winner dropdown
        local names = ObisLootAddon:GetMemberNamesOfCurrentId()
        local playerDD = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        playerDD:SetRelativeWidth(0.22)
        playerDD:SetUserData("item", itemLink)
        playerDD:SetUserData("winner", winner)
        playerDD:SetText(coloredName)
        playerDD:SetList(names)
        playerDD:SetCallback("OnValueChanged", function(widget, _, index)
            local item = widget:GetUserData("item")
            local gew = widget:GetUserData("winner")
            for _, w in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
                if w.player.guid == gew.player.guid then
                    w.player = ObisLootAddon:GetPlayer(widget.list[index])
                end
            end
            ObisLootAddon:SaveId()
            ObisLootAddon:BroadcastWinners(item)
            ObisLootAddon:UpdateBossPanel()
        end)

        -- Dynamic pullout sizing
---@diagnostic disable-next-line: invisible, undefined-field
        playerDD.button:HookScript("OnClick", function()
---@diagnostic disable-next-line: undefined-field
            if playerDD.pullout then
                local listHeight = #names * 24 + 16
---@diagnostic disable-next-line: invisible
                local frameHeight = PanelFrame.frame:GetHeight()
---@diagnostic disable-next-line: undefined-field
                playerDD.pullout:SetMaxHeight(math.min(listHeight, frameHeight))
            end
        end)
        group:AddChild(playerDD)

        -- Roll art dropdown
        local rollArtDD = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        rollArtDD:SetRelativeWidth(0.12)
        rollArtDD:SetUserData("item", itemLink)
        rollArtDD:SetUserData("winner", winner)
        rollArtDD:SetList(ROLL_ART_LABELS)
        for i, art in ipairs(ROLL_ART_LIST) do
            if art == winner.rollArt then
                rollArtDD:SetValue(i)
                break
            end
        end
        rollArtDD:SetCallback("OnValueChanged", function(widget, _, index)
            local item = widget:GetUserData("item")
            local gew = widget:GetUserData("winner")
            for _, w in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
                if w.player.guid == gew.player.guid then
                    w.rollArt = ROLL_ART_LIST[index]
                end
            end
            ObisLootAddon:SaveId()
            ObisLootAddon:BroadcastWinners(item)
        end)
        group:AddChild(rollArtDD)
    else
        -- Read-only winner + badge
        local winnerLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
        winnerLabel:SetRelativeWidth(0.22)
        winnerLabel:SetText(coloredName)
        group:AddChild(winnerLabel)

        local badgeLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
        badgeLabel:SetRelativeWidth(0.12)
        badgeLabel:SetText(UI.FormatRollBadge(winner.roll, winner.rollArt))
        group:AddChild(badgeLabel)
    end

    -- Print rolls button (manager)
    if isManager then
        local printBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
        printBtn:SetRelativeWidth(0.12)
        printBtn:SetText("Rolls")
        printBtn:SetCallback("OnClick", function()
            ObisLootAddon:PrintListInChat(itemLink)
        end)
        group:AddChild(printBtn)
    end

    -- Trade status / button
    if isManager and isCurrent then
        local traded = ObisLootAddon:IsTraded(itemLink, winner.player.guid, winner)
        if traded then
            local tradedLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
            tradedLabel:SetRelativeWidth(0.14)
            tradedLabel:SetText("|cff2ecc71OK|r")
            group:AddChild(tradedLabel)
        else
            local tradeBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
            tradeBtn:SetRelativeWidth(0.14)
            local inRange = ObisLootAddon:IsInTradeRange(winner.player.name)
            if inRange then
                tradeBtn:SetText("|cff2ecc71o|r" .. " Handeln")
            else
                tradeBtn:SetText("|cffe74c3co|r" .. " Handeln")
            end
            tradeBtn:SetCallback("OnClick", function()
                ObisLootAddon:StartTrade(winner.player.name, itemLink)
            end)
            group:AddChild(tradeBtn)

            -- Register for range ticker
            table.insert(tradeButtons, {
                button = tradeBtn,
                winnerName = winner.player.name,
                itemLink = itemLink,
            })
        end
    elseif not isManager then
        local traded = ObisLootAddon:IsTraded(itemLink, winner.player.guid, winner)
        if traded then
            local tradedLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
            tradedLabel:SetRelativeWidth(0.14)
            tradedLabel:SetText(UI.Colorize("Traded", UI.Colors.Traded))
            group:AddChild(tradedLabel)
        elseif isCurrent then
            local badgeLabel2 = AceGUI:Create("Label") --[[@as AceGUILabel]]
            badgeLabel2:SetRelativeWidth(0.14)
            badgeLabel2:SetText(UI.FormatRollBadge(winner.roll, winner.rollArt))
            group:AddChild(badgeLabel2)
        end
    end

    -- Detail container for expand/collapse (avoids full panel rebuild)
    local detailGroup = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    detailGroup:SetFullWidth(true)
    detailGroup:SetLayout("List")

    local function fillRollDetail()
        detailGroup:ReleaseChildren()
        if not itemData.rolls or #itemData.rolls == 0 then return end

        local sortedRolls = {}
        for _, r in ipairs(itemData.rolls) do table.insert(sortedRolls, r) end
        table.sort(sortedRolls, Core.SortRolls)

        local tiers = {
            { key = "mainspec", label = "Mainspec", color = UI.Colors.MS },
            { key = "offspec",  label = "Offspec",  color = UI.Colors.OS },
            { key = "transmog", label = "Transmog",  color = UI.Colors.TMog },
        }

        for _, tier in ipairs(tiers) do
            local tierRolls = {}
            for _, roll in ipairs(sortedRolls) do
                if roll.rollArt == tier.key then
                    table.insert(tierRolls, roll)
                end
            end
            if #tierRolls > 0 then
                local tierHeader = AceGUI:Create("Label") --[[@as AceGUILabel]]
                tierHeader:SetFullWidth(true)
                tierHeader:SetText("  " .. UI.Colorize(tier.label, tier.color))
                detailGroup:AddChild(tierHeader)

                for _, roll in ipairs(tierRolls) do
                    local rollLabel = AceGUI:Create("Label") --[[@as AceGUILabel]]
                    rollLabel:SetFullWidth(true)
                    local rPlayer = ObisLootAddon:GetPlayer(roll.player.guid, roll.player) or roll.player
                    local name = rPlayer.GetColoredName and rPlayer:GetColoredName() or rPlayer.name or "Unbekannt"
                    local mainTag = roll.player.isMain
                        and UI.Colorize(" Main", UI.Colors.TextDim)
                        or UI.Colorize(" Alt", UI.Colors.TextDim)
                    rollLabel:SetText("    " .. name .. mainTag ..
                        "  " .. UI.FormatRollBadge(roll.roll, roll.rollArt))
                    detailGroup:AddChild(rollLabel)
                end
            end
        end
    end

    -- Expand/collapse button for roll details (all users)
    local expandBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.05)
    expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
        if expandedItems[itemLink] then
            fillRollDetail()
        else
            detailGroup:ReleaseChildren()
        end
        if currentScroll then currentScroll:DoLayout() end
    end)
    group:AddChild(expandBtn)
    group:AddChild(detailGroup)

    if expandedItems[itemLink] then
        fillRollDetail()
    end

    return group
end

-- ============================================================================
-- Item row: UNRESOLVED (no winners, not in pool — legacy/manual)
-- ============================================================================

local function CreateUnresolvedRow(itemLink, itemData, isCurrent)
    local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    local countText = itemData.count and itemData.count > 1 and (" x" .. itemData.count) or ""
    local itemLabel = CreateItemLabel(group, itemLink, countText)
    itemLabel:SetRelativeWidth(0.50)
    group:AddChild(itemLabel)

    if ObisLootAddon:IsManager() and isCurrent then
        -- Manual assignment controls
        local names = ObisLootAddon:GetMemberNamesOfCurrentId()

        local manualRollArt = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        manualRollArt:SetRelativeWidth(0.12)
        manualRollArt:SetList({ "MS", "OS", "TMog" })
        manualRollArt:SetValue(1)
        group:AddChild(manualRollArt)

        local manualPlayer = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        manualPlayer:SetRelativeWidth(0.20)
        manualPlayer:SetList(names)
        manualPlayer:SetCallback("OnValueChanged", function(widget, _, index)
            local selectedName = widget.list[index]
            local player = ObisLootAddon:GetPlayer(selectedName)
            if not player then return end

            for _, w in ipairs(itemData.gewinner) do
                if w.player.guid == player.guid then
                    ObisLootAddon:Print("Spieler bereits zugewiesen.")
                    return
                end
            end

            local rollArts = { "mainspec", "offspec", "transmog" }
            local artIndex = manualRollArt:GetValue() or 1
            table.insert(itemData.gewinner, {
                player = player,
                roll = 0,
                rollArt = rollArts[artIndex],
            })
            ObisLootAddon:SaveId()
            ObisLootAddon:BroadcastWinners(itemLink)
            ObisLootAddon:UpdateBossPanel()
        end)
        group:AddChild(manualPlayer)

        -- Roll start button
        local isRolling = ObisLootAddon.currentItem == itemLink
        if isRolling then
            local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
            label:SetText(UI.Colorize("* Rolling...", UI.Colors.Rolling))
            label:SetRelativeWidth(0.18)
            group:AddChild(label)
        else
            local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
            rollBtn:SetText("Roll starten")
            rollBtn:SetRelativeWidth(0.18)
            rollBtn:SetCallback("OnClick", function()
                ObisLootAddon.currentItem = itemLink
                local data = ObisLootAddon.currentId.items[itemLink]
                data.rolls = {}
                data.drawCandidates = nil
                data.rerollCandidates = nil
                SendChatMessage("Gewürfelt wird für: " .. itemLink, "RAID")
                ObisLootAddon:UpdateBossPanel()
                ObisLootAddon:RegisterEvent("CHAT_MSG_SYSTEM")
            end)
            group:AddChild(rollBtn)
        end
    else
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        if ObisLootAddon.currentItem == itemLink then
            label:SetText(UI.Colorize("* Rolling...", UI.Colors.Rolling))
        else
            label:SetText(UI.Colorize("Warte auf Roll...", UI.Colors.TextDim))
        end
        label:SetRelativeWidth(0.50)
        group:AddChild(label)
    end

    return group
end

-- ============================================================================
-- Determine item state and create appropriate row
-- ============================================================================

local function CreateItemRow(itemLink, itemData, isCurrent)
    local isCurrentlyRolling = ObisLootAddon.currentItem == itemLink

    -- Currently rolling → expanded rolling view
    if isCurrentlyRolling and isCurrent then
        return CreateRollingRow(itemLink, itemData)
    end

    local poolEntry = ObisLootAddon.lootPool[itemLink]

    -- Has winners → resolved rows (one per winner)
    if itemData.gewinner and #itemData.gewinner > 0 then
        local rows = {}
        local total = #itemData.gewinner
        for i, winner in ipairs(itemData.gewinner) do
            local copyLabel = total > 1 and (" (" .. i .. "/" .. total .. ")") or nil
            table.insert(rows, CreateResolvedRow(itemLink, winner, itemData, isCurrent, copyLabel))
        end
        -- Further copies without a winner
        if isCurrent and poolEntry then
            table.insert(rows, CreatePreSelectionRow(itemLink, poolEntry))
        elseif isCurrent and ObisLootAddon:IsManager() and (itemData.count or 0) > total then
            table.insert(rows, CreateUnresolvedRow(itemLink, itemData, isCurrent))
        end
        return rows
    end

    -- In loot pool → pre-selection
    if poolEntry and isCurrent then
        return CreatePreSelectionRow(itemLink, poolEntry)
    end

    -- Fallback: unresolved (no pool entry, no winners)
    return CreateUnresolvedRow(itemLink, itemData, isCurrent)
end

-- ============================================================================
-- Boss section (collapsible in history mode)
-- ============================================================================

local function AddBossSection(scroll, bossName, items, itemOrder, isCurrent, collapsible)
    -- Boss heading
    local headerGroup = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    headerGroup:SetFullWidth(true)
    headerGroup:SetLayout("Flow")

    local bossLabel = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    local itemCount = 0
    for _ in pairs(items) do itemCount = itemCount + 1 end
    local resolvedCount = 0
    for _, data in pairs(items) do
        if data.gewinner and #data.gewinner > 0 then resolvedCount = resolvedCount + 1 end
    end

    local bossKey = bossName or "__no_boss__"
    local isExpanded = not collapsible or expandedBosses[bossKey] ~= false

    local arrow = collapsible and (isExpanded and "v " or "> ") or ""
    bossLabel:SetFullWidth(true)
    bossLabel:SetText(UI.Colorize(arrow .. (bossName or "Unknown"), { r = 1, g = 1, b = 1 }) ..
        "  " .. UI.Colorize(itemCount .. " items · " .. resolvedCount .. " resolved", UI.Colors.TextDim))
    bossLabel:SetFontObject(GameFontNormal)

    -- Items container (avoids full panel rebuild on boss toggle)
    local itemsGroup = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    itemsGroup:SetFullWidth(true)
    itemsGroup:SetLayout("List")

    local function fillBossItems()
        itemsGroup:ReleaseChildren()

        local function addItem(itemLink, data)
            if type(itemLink) ~= "string" then return end

            local result = CreateItemRow(itemLink, data, isCurrent)
            if type(result) == "table" and result.type then
                itemsGroup:AddChild(result)
            elseif type(result) == "table" then
                for _, row in ipairs(result) do
                    itemsGroup:AddChild(row)
                end
            end
        end

        if itemOrder and #itemOrder > 0 then
            for _, itemLink in ipairs(itemOrder) do
                local data = items[itemLink]
                if data then addItem(itemLink, data) end
            end
        else
            for itemLink, data in pairs(items) do
                addItem(itemLink, data)
            end
        end
    end

    if collapsible then
        bossLabel:SetCallback("OnClick", function()
            if expandedBosses[bossKey] == nil then
                expandedBosses[bossKey] = false
            else
                expandedBosses[bossKey] = not expandedBosses[bossKey]
            end
            -- Full rebuild: keeps sibling boss sections from being mis-sized
            -- by an empty itemsGroup container after List layout. Scroll
            -- position is preserved by UpdateBossPanel.
            ObisLootAddon:UpdateBossPanel()
        end)
    end

    headerGroup:AddChild(bossLabel)
    scroll:AddChild(headerGroup)
    scroll:AddChild(itemsGroup)

    if isExpanded then
        fillBossItems()
    end
end

-- ============================================================================
-- Group items by boss name
-- ============================================================================

local function GroupItemsByBoss(id)
    local bosses = {}     -- bossName -> {items}
    local bossOrder = {}  -- ordered boss names
    local itemOrder = id.dropOrder and #id.dropOrder > 0 and id.dropOrder

    local function processItem(itemLink, data)
        if type(itemLink) ~= "string" then return end
        local boss = data.bossName or "Unknown"
        if not bosses[boss] then
            bosses[boss] = {}
            table.insert(bossOrder, boss)
        end
        bosses[boss][itemLink] = data
    end

    if itemOrder then
        for _, itemLink in ipairs(itemOrder) do
            local data = id.items[itemLink]
            if data then processItem(itemLink, data) end
        end
    else
        for itemLink, data in pairs(id.items) do
            processItem(itemLink, data)
        end
    end

    return bosses, bossOrder, itemOrder
end

-- ============================================================================
-- Active mode: current boss loot
-- ============================================================================

local function BuildActiveContent(scroll)
    local id = ObisLootAddon.currentId
    if not id or not next(id.items) then
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        label:SetFullWidth(true)
        label:SetText(UI.Colorize("No active loot.", UI.Colors.TextDim))
        scroll:AddChild(label)
        return
    end

    local bosses, bossOrder, itemOrder = GroupItemsByBoss(id)

    for _, bossName in ipairs(bossOrder) do
        local bossItems = bosses[bossName]
        -- For active mode, keep boss-level item ordering from dropOrder
        local bossItemOrder = {}
        if itemOrder then
            for _, link in ipairs(itemOrder) do
                if bossItems[link] then
                    table.insert(bossItemOrder, link)
                end
            end
        end
        AddBossSection(scroll, bossName, bossItems, bossItemOrder, true, true)
    end
end

-- ============================================================================
-- History mode: past raids with collapsible bosses
-- ============================================================================

local function BuildHistoryContent(scroll, raidId)
    local id
    if raidId == "__ALL__" then
        -- Build combined view
        -- Current first
        if ObisLootAddon.currentId.raidId and next(ObisLootAddon.currentId.items) then
            local raidHeading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
            raidHeading:SetText(ObisLootAddon.currentId.raidId .. " (aktuell)")
            raidHeading:SetFullWidth(true)
            scroll:AddChild(raidHeading)

            local bosses, bossOrder, itemOrder = GroupItemsByBoss(ObisLootAddon.currentId)
            for _, bossName in ipairs(bossOrder) do
                local bossItems = bosses[bossName]
                local bossItemOrder = {}
                if itemOrder then
                    for _, link in ipairs(itemOrder) do
                        if bossItems[link] then table.insert(bossItemOrder, link) end
                    end
                end
                AddBossSection(scroll, bossName, bossItems, bossItemOrder, true, true)
            end
        end

        -- Past raids
        for histRaidId, histId in pairs(ObisLootCharDB.History or {}) do
            if histRaidId ~= (ObisLootAddon.currentId.raidId or "") and next(histId.items) then
                local raidHeading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
                raidHeading:SetText(histRaidId)
                raidHeading:SetFullWidth(true)
                scroll:AddChild(raidHeading)

                local bosses, bossOrder, itemOrder = GroupItemsByBoss(histId)
                for _, bossName in ipairs(bossOrder) do
                    local bossItems = bosses[bossName]
                    local bossItemOrder = {}
                    if itemOrder then
                        for _, link in ipairs(itemOrder) do
                            if bossItems[link] then table.insert(bossItemOrder, link) end
                        end
                    end
                    AddBossSection(scroll, bossName, bossItems, bossItemOrder, false, true)
                end
            end
        end
        return
    end

    -- Single raid
    id = ObisLootCharDB.History[raidId] or ObisLootAddon.currentId
    local isCurrent = (id == ObisLootAddon.currentId)

    if not next(id.items) then
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        label:SetFullWidth(true)
        label:SetText(UI.Colorize("No items for this raid.", UI.Colors.TextDim))
        scroll:AddChild(label)
        return
    end

    local bosses, bossOrder, itemOrder = GroupItemsByBoss(id)
    for _, bossName in ipairs(bossOrder) do
        local bossItems = bosses[bossName]
        local bossItemOrder = {}
        if itemOrder then
            for _, link in ipairs(itemOrder) do
                if bossItems[link] then table.insert(bossItemOrder, link) end
            end
        end
        AddBossSection(scroll, bossName, bossItems, bossItemOrder, isCurrent, true)
    end
end

-- ============================================================================
-- Public API
-- ============================================================================

---Full rebuild of the panel content.
function ObisLootAddon:UpdateBossPanel()
    -- Auto-open panel when loot arrives and panel is not yet shown
    local hasActiveLoot = next(self.lootPool) ~= nil or self.currentItem ~= nil
    if not hasActiveLoot then
        -- Loot cycle ended: allow next cycle to auto-open again
        userDismissedPanel = false
    end
    if not PanelFrame then
        if hasActiveLoot and not userDismissedPanel then
            self:ToggleBossPanel()
        end
        return
    end

    -- Reset range ticker state
    StopRangeTicker()
    tradeButtons = {}

    -- Save scroll position before rebuild
    if currentScroll and currentScroll.localstatus then
        savedScrollValue = currentScroll.localstatus.scrollvalue or 0
    end

    contentWrapper:ReleaseChildren()

    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("List")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    -- Seed scroll value before children are added so the initial layout
    -- uses the saved position instead of snapping to 0 (and visibly
    -- jumping back) before a deferred restore can fire.
---@diagnostic disable-next-line: invisible
    if savedScrollValue > 0 and scroll.localstatus then
---@diagnostic disable-next-line: invisible
        scroll.localstatus.scrollvalue = savedScrollValue
    end

    if hasActiveLoot then
        BuildActiveContent(scroll)
    else
        -- History mode: embed raid selector at top of scroll content
        local historyDropdown = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        historyDropdown:SetFullWidth(true)

        local historyList = {}
        local historyOrder = {}
        historyList["__ALL__"] = "Alle Raids"
        table.insert(historyOrder, "__ALL__")
        if self.currentId.raidId then
            historyList[self.currentId.raidId] = self.currentId.raidId .. " (aktuell)"
            table.insert(historyOrder, self.currentId.raidId)
        end
        for raidId, _ in pairs(ObisLootCharDB.History or {}) do
            if raidId ~= (self.currentId.raidId or "") then
                historyList[raidId] = raidId
                table.insert(historyOrder, raidId)
            end
        end
        historyDropdown:SetList(historyList, historyOrder)
        historyDropdown:SetValue("__ALL__")

        historyDropdown:SetCallback("OnValueChanged", function(_, _, raidId)
            -- Remove everything after the dropdown, then rebuild
            local children = scroll.children
            for i = #children, 2, -1 do
                children[i]:Release()
                children[i] = nil
            end
            BuildHistoryContent(scroll, raidId)
            scroll:DoLayout()
        end)

        scroll:AddChild(historyDropdown)
        BuildHistoryContent(scroll, "__ALL__")
    end

    contentWrapper:AddChild(scroll)

    currentScroll = scroll

    -- Restore scroll position after layout settles
    if savedScrollValue > 0 then
        C_Timer.After(0, function()
            if currentScroll and currentScroll.localstatus then
                currentScroll.localstatus.scrollvalue = savedScrollValue
                currentScroll:FixScroll()
            end
        end)
    end

    -- Start range ticker if there are trade buttons
    if #tradeButtons > 0 then
        StartRangeTicker()
    end
end

---Lightweight update of scrollable rolls area only.
---Called on each incoming CHAT_MSG_SYSTEM roll message.
function ObisLootAddon:RefreshRollDisplay()
    -- For now, delegate to full rebuild. The scrollable area is rebuilt
    -- efficiently since only the rolling item expands.
    -- A future optimization could update only the roll scroll frame.
    if PanelFrame then
        self:UpdateBossPanel()
    end
end

---Reset the dismissed flag so the next loot cycle can auto-open the panel.
---Called on new boss kill (`ENCOUNTER_END`).
function ObisLootAddon:ResetPanelDismissed()
    userDismissedPanel = false
end

---Toggle the boss panel. Shows active mode if loot is pending, else history.
function ObisLootAddon:ToggleBossPanel()
    if PanelFrame and PanelFrame:IsShown() then
        PanelFrame:Release()
        PanelFrame = nil
        contentWrapper = nil
        currentScroll = nil
        return
    end

    -- Manual open clears the dismissed flag
    userDismissedPanel = false
    savedScrollValue = 0
    currentScroll = nil

    PanelFrame = CreatePanelFrame()

    -- Persistent content wrapper
    contentWrapper = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    contentWrapper:SetLayout("Fill")
    contentWrapper:SetFullWidth(true)
    contentWrapper:SetFullHeight(true)
    PanelFrame:AddChild(contentWrapper)

    self:UpdateBossPanel()
end

-- Aliases for backward compatibility during migration
ObisLootAddon.ToggleMainFrame = ObisLootAddon.ToggleBossPanel
ObisLootAddon.UpdateLootPopup = ObisLootAddon.UpdateBossPanel
ObisLootAddon.UpdateRollDisplay = ObisLootAddon.RefreshRollDisplay
ObisLootAddon.ToggleLootPopup = ObisLootAddon.ToggleBossPanel
