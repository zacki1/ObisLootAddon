--- BossLootPanel.lua - Unified boss loot panel.
--- Replaces gui.lua, liverolls.lua, and LootPopup.lua with a single panel
--- that handles pre-selection, rolling, results, and trade.

local AceGUI = LibStub("AceGUI-3.0")
local Core = ObisLootAddon.Core
local UI = ObisLootAddon.UIHelpers

-- Widgets created while a row is being built, see BuildRowSafely
local createdWidgets = nil

local openDropdown = nil       -- dropdown the player is choosing from
local rebuildWaiting = false   -- rebuild requested while a dropdown was open

---A rebuild releases all widgets, which would close a dropdown in the player's
---hands. So the rebuild waits until it is closed.
---@param dropdown AceGUIDropdown
local function HoldRebuildWhileOpen(dropdown)
    dropdown:SetCallback("OnOpened", function() openDropdown = dropdown end)
    dropdown:SetCallback("OnClosed", function()
        if openDropdown == dropdown then openDropdown = nil end
        if not rebuildWaiting then return end
        rebuildWaiting = false
        C_Timer.After(0, function() ObisLootAddon:RefreshRollDisplay(true) end)
    end)
end

---Create an AceGUI widget and remember it while a row is being built.
---Containers start paused, otherwise they lay out everything for each added child.
---RebuildBossPanel resumes them once the content is complete.
---@param widgetType string
local function CreateWidget(widgetType)
    local widget = AceGUI:Create(widgetType)
    if createdWidgets then table.insert(createdWidgets, widget) end
    if widget.children then widget:PauseLayout() end
    if widgetType == "Dropdown" then HoldRebuildWhileOpen(widget) end
    return widget
end

-- Panel state
local PanelFrame = nil
local contentWrapper = nil    -- persistent SimpleGroup wrapper
local expandedItems = {}      -- tracks which items have expanded detail
local expandedBosses = {}     -- tracks which boss sections are expanded (history mode)
local expandedRerolls = {}    -- tracks which items show previous roll
local rangeTicker = nil       -- single ticker for all trade range checks
local tradeButtons = {}       -- {frame, winnerName, itemLink} refs for range updates
local preSelectionRows = {}   -- itemLink -> function that refreshes the row in place
local updatePassButton = nil   -- refreshes the "Rest passen" button in place
local settingsButton = nil     -- raw button at the bottom of the panel, created once
local savedScrollValue = 0
local currentScroll = nil     -- reference to active ScrollFrame widget
local selectedRaidId = nil    -- raid shown in history mode (nil = current or newest)
local lastRollingItem = nil   -- item being rolled at the last rebuild
local inFight = false         -- boss fight in progress, do not open the panel
local reopenAfterFight = false
local userDismissedPanel = false  -- true when user closed panel while loot was active

local REMOVE_WINNER = "__REMOVE__"  -- entry in the winner dropdown
local ROLL_ART_LIST = { "mainspec", "offspec", "transmog" }
local ROLL_ART_LABELS = { "MS", "OS", "TMog" }

-- Small by default: loot is handed out while the raid moves to the next boss
local PANEL_SIZE = { width = 520, height = 400, minWidth = 480, minHeight = 200 }

---Label of the trade button: green in trade range, grey otherwise
local function TradeButtonText(inRange)
    return UI.Colorize("Handeln", inRange and UI.Colors.Traded or UI.Colors.TextDim)
end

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
                entry.button:SetText(TradeButtonText(inRange))
            end
        end
    end)
end

-- ============================================================================
-- Frame creation & lifecycle
-- ============================================================================

---AceGUI windows have no place for own buttons in their bottom bar and share their
---frames with other addons, so this button is only attached while the panel is open.
local function AttachSettingsButton(frame)
    if not settingsButton then
        settingsButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        settingsButton:SetSize(110, 20)
        settingsButton:SetText("Einstellungen")
        settingsButton:SetScript("OnClick", function() ObisLootAddon:ToggleSettings() end)
    end
    settingsButton:SetParent(frame)
    settingsButton:ClearAllPoints()
    settingsButton:SetPoint("BOTTOMLEFT", 17, 17)
    settingsButton:Show()
end

local function DetachSettingsButton()
    settingsButton:Hide()
    settingsButton:SetParent(UIParent)
end

local function CreatePanelFrame()
    local frame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
    frame:SetTitle("ObisLootAddon")
    UI.SetupWindow(frame, "ObisLootAddonPanel", PANEL_SIZE, DetachSettingsButton)
---@diagnostic disable-next-line: invisible
    AttachSettingsButton(frame.frame)
    openDropdown, rebuildWaiting = nil, false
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
        preSelectionRows = {}
        updatePassButton = nil
    end)
---@diagnostic disable-next-line: invisible
    frame.statustext:GetParent():Hide()

    -- Apply dark backdrop
---@diagnostic disable-next-line: invisible
    UI.ApplyDarkBackdrop(frame.frame)

    UI.DeferLayoutOnResize(frame)

    return frame
end

---Fill a dropdown with all raid members once the mouse is over it. Filling creates
---one widget per member, which is slow when done for every row of each rebuild.
---@param dropdown AceGUIDropdown
---@param extraValue string? further entry above the members
---@param extraText string?
local function FillWithMembersOnHover(dropdown, extraValue, extraText)
    local filled = false
    dropdown:SetCallback("OnEnter", function()
        if filled then return end
        filled = true
        local names, nameOrder = ObisLootAddon:GetMemberListOfCurrentId()
        if extraValue then
            names[extraValue] = extraText
            table.insert(nameOrder, 1, extraValue)
        end
        dropdown:SetList(names, nameOrder)
        -- Limit the pullout to the panel height. AceGUI resets this on release.
---@diagnostic disable-next-line: invisible, undefined-field
        dropdown.pullout:SetMaxHeight(math.min(#nameOrder * 24 + 34, PanelFrame.frame:GetHeight()))
    end)
end

---Class-colored name. Players from sync messages or saved data are plain tables
---without methods, so resolve them first.
---@param player player
---@return string
local function ColoredNameOf(player)
    local resolved = ObisLootAddon:GetPlayer(player.guid, player)
    return resolved and resolved:GetColoredName() or player.name or "Unbekannt"
end

-- ============================================================================
-- Item icon with quality border
-- ============================================================================

---@param parent AceGUIContainer
---@param itemLink string
---@return AceGUIInteractiveLabel
local ICON_WIDTH = 0.04

---Add icon and name of an item to a row, both with the item tooltip.
---The icon is a widget of its own because AceGUI puts label images above texts
---narrower than 200.
---@param group AceGUISimpleGroup
---@param itemLink string
---@param relativeWidth number width of icon and name together
---@param extraText string?
local function AddItemLabel(group, itemLink, relativeWidth, extraText)
    local icon = CreateWidget("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    icon:SetImage(Item:CreateFromItemLink(itemLink):GetItemIcon() --[[@as number]])
    icon:SetRelativeWidth(ICON_WIDTH)
    local label = CreateWidget("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
    label:SetText(itemLink .. (extraText or ""))
    label:SetRelativeWidth(relativeWidth - ICON_WIDTH)

    for _, widget in ipairs({ icon, label }) do
        widget:SetCallback("OnEnter", function()
---@diagnostic disable-next-line: invisible
            GameTooltip:SetOwner(widget.frame, "ANCHOR_TOP")
            GameTooltip:SetHyperlink(itemLink)
            GameTooltip:AddLine("Strg-Klick: anprobieren, Umschalt-Klick: in den Chat", 0.6, 0.6, 0.6)
            GameTooltip:Show()
            GameTooltip_ShowCompareItem(GameTooltip)
        end)
        widget:SetCallback("OnLeave", function()
            GameTooltip_HideShoppingTooltips(GameTooltip)
            GameTooltip:Hide()
        end)
        widget:SetCallback("OnClick", function() HandleModifiedItemClick(itemLink) end)
        group:AddChild(widget)
    end
end

-- ============================================================================
-- Selection buttons (MS/OS/TMog/Pass)
-- ============================================================================

-- Relative widths, wide enough for a two-digit count at the minimum window size
local SELECTIONS = {
    { key = "mainspec", label = "MS",   width = 0.10 },
    { key = "offspec",  label = "OS",   width = 0.10 },
    { key = "transmog", label = "TMog", width = 0.13 },
    { key = "pass",     label = "Pass", width = 0.12 },
}

---Show how many players chose this button and whether it is the player's choice.
local function UpdateSelectionButton(btn, selection, count, currentSelection)
    local label = selection.label
    if count > 0 then label = label .. " " .. count end
    local isChosen = currentSelection == selection.key
    if isChosen then label = UI.Colorize(label, { r = 1, g = 1, b = 1 }) end
    UI.HighlightButton(btn, isChosen and UI.Colors[UI.RollArtColor[selection.key] or "Pass"] or nil)
---@diagnostic disable-next-line: invisible
    btn.frame:SetAlpha(currentSelection and not isChosen and 0.6 or 1)
    btn:SetText(label)
end

-- ============================================================================
-- Build expanded detail text (who selected what)
-- ============================================================================

---@param candidates candidate[]
---@return string names, boolean hasUnknown some of them are not inspected yet
local function CandidateNames(candidates)
    local names, hasUnknown = {}, false
    for _, candidate in ipairs(candidates) do
        local player = ObisLootAddon:GetPlayer(candidate.guid)
        if player then
            hasUnknown = hasUnknown or candidate.unknown or false
            table.insert(names, player:GetColoredName() .. (candidate.unknown and UI.Colorize("?", UI.Colors.TextDim) or ""))
        end
    end
    return table.concat(names, ", "), hasUnknown
end

local function BuildDetailText(preSelections, candidates)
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
    -- Who has not chosen but could use the item. They may still roll in chat.
    local undecided = {}
    for _, candidate in ipairs(candidates) do
        if not preSelections[candidate.guid] then table.insert(undecided, candidate) end
    end
    if #undecided > 0 then
        local names, hasUnknown = CandidateNames(undecided)
        table.insert(lines, "  " .. UI.Colorize("Auch möglich: ", UI.Colors.Rolling) .. names)
        if hasUnknown then
            table.insert(lines, "  " .. UI.Colorize("? = Ausrüstung noch nicht geprüft", UI.Colors.TextDim))
        end
    end
    return table.concat(lines, "\n")
end

-- ============================================================================
-- Item row: PRE-SELECTION state
-- ============================================================================

---Add the MS/OS/TMog/Pass buttons. Before a roll they save the choice, during a
---roll they roll at once.
---@return fun() update shows changed choices
local function AddSelectionButtons(group, itemLink, poolEntry)
    local eligible = true
    if poolEntry.isToken and ObisLootCharDB.tokenHandling then
        eligible = IsEquippableItem(itemLink)
    end

    local buttons = {}
    for i, selection in ipairs(SELECTIONS) do
        local btn = CreateWidget("Button") --[[@as AceGUIButton]]
        btn:SetRelativeWidth(selection.width)
        UI.CompactButton(btn)
        btn:SetCallback("OnClick", function()
            ObisLootAddon:SetPreSelection(itemLink, selection.key)
        end)
        group:AddChild(btn)
        buttons[i] = btn
    end

    local function update()
        local counts = Core.CountPreSelections(poolEntry.preSelections)
        local currentSelection = poolEntry.preSelections[UnitGUID("player")]
        local hasRolled = ObisLootAddon.rolledItem == itemLink
        for i, selection in ipairs(SELECTIONS) do
            local needsEligible = selection.key == "mainspec" or selection.key == "offspec"
            buttons[i]:SetDisabled(hasRolled or needsEligible and not eligible)
            UpdateSelectionButton(buttons[i], selection, counts[selection.key], currentSelection)
        end
    end
    update()
    return update
end

local function CreatePreSelectionRow(itemLink, poolEntry)
    local group = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    local isManager = ObisLootAddon:IsManager()
    local countText = poolEntry.count > 1 and (" x" .. poolEntry.count) or ""
    local tokenTag = poolEntry.isToken and " |cffffff00[Set]|r" or ""

    local rollTag = ""
    if ObisLootAddon.remoteRoll == itemLink then
        rollTag = "\n" .. UI.Colorize(ObisLootAddon.rolledItem == itemLink and "Gewürfelt" or "Würfeln läuft", UI.Colors.Rolling)
    end

    -- Item label
    AddItemLabel(group, itemLink, isManager and 0.26 or 0.49, countText .. tokenTag .. rollTag)

    local updateButtons = AddSelectionButtons(group, itemLink, poolEntry)

    -- How many raid members could use the item (manager)
    local summary
    if isManager then
        summary = CreateWidget("Label") --[[@as AceGUILabel]]
        summary:SetRelativeWidth(0.14)
        summary:SetJustifyH("CENTER")
        group:AddChild(summary)
    end

    local candidates = {}
    local function updateSelections()
        updateButtons()
        if summary then
            candidates = ObisLootAddon:GetCandidates(itemLink)
            summary:SetText(#candidates .. " möglich")
        end
    end
    updateSelections()

    -- Roll button (manager)
    if isManager then
        local rollBtn = CreateWidget("Button") --[[@as AceGUIButton]]
        rollBtn:SetRelativeWidth(0.09)
        UI.CompactButton(rollBtn)
        local isRolling = ObisLootAddon:IsRolling()
        rollBtn:SetDisabled(isRolling)
        rollBtn:SetText(isRolling and "Roll" or UI.Colorize("Roll", UI.Colors.Traded))
        rollBtn:SetCallback("OnClick", function()
            ObisLootAddon:StartLootRoll(itemLink)
        end)
        group:AddChild(rollBtn)
    end

    -- Detail container for expand/collapse (avoids full panel rebuild)
    local detailGroup = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    detailGroup:SetFullWidth(true)
    detailGroup:SetLayout("List")

    local function fillPreSelectionDetail()
        detailGroup:ReleaseChildren()
        local detailText = BuildDetailText(poolEntry.preSelections, candidates)
        if detailText ~= "" then
            local detail = CreateWidget("Label") --[[@as AceGUILabel]]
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
                local tokenDetail = CreateWidget("Label") --[[@as AceGUILabel]]
                tokenDetail:SetFullWidth(true)
                tokenDetail:SetText("  " .. UI.Colorize("Token: ", UI.Colors.Rolling) .. table.concat(tokenLines, " "))
                detailGroup:AddChild(tokenDetail)
            end
        end
    end

    -- Expand/collapse button
    local expandBtn = CreateWidget("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.05)
    UI.CompactButton(expandBtn)
    expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
        if expandedItems[itemLink] then
            fillPreSelectionDetail()
        else
            detailGroup:ReleaseChildren()
        end
        UI.LayoutRow(group)
    end)
    group:AddChild(expandBtn)
    group:AddChild(detailGroup)

    if expandedItems[itemLink] then
        fillPreSelectionDetail()
    end

    preSelectionRows[itemLink] = function()
        -- The item dropped again: this row shows the old entry
        if ObisLootAddon.lootPool[itemLink] ~= poolEntry then return ObisLootAddon:UpdateBossPanel() end
        updateSelections()
        if expandedItems[itemLink] then
            fillPreSelectionDetail()
            UI.LayoutRow(group)
        end
    end

    return group
end

-- ============================================================================
-- Item row: ROLLING state (with inline scrollable rolls)
-- ============================================================================

---Text of a roll with everything that decides about winning.
---@param roll roll
---@param wins integer? earlier wins, unknown for old rolls
---@param standing string? shown behind the roll
local function RollText(roll, wins, standing)
    local text = ColoredNameOf(roll.player) ..
        UI.Colorize(roll.player.isMain and " Main" or " Twink", UI.Colors.TextDim) ..
        "  " .. UI.FormatRollBadge(roll.roll, roll.rollArt)
    if wins and wins > 0 then
        text = text .. UI.Colorize(" · " .. wins .. (wins == 1 and " Gewinn" or " Gewinne"), UI.Colors.TextDim)
    end
    if standing then text = text .. "  " .. standing end
    return text
end

---Rolls in the order that decides about winning, and who would win right now.
---@param itemData item
---@return roll[] ranking
---@return {[roll]: string} standing
local function GetStanding(itemData)
    local isDraw = itemData.drawCandidates ~= nil
    local openCount = (itemData.count or 1) - #itemData.gewinner
    local winners, tied, ranking = Core.DecideRolls(itemData.rolls or {}, openCount, function(roll)
        -- After a draw the certain winners already have this win
        if isDraw then return roll.wins end
        return ObisLootAddon:GetWins(roll, itemData)
    end)
    local standing = {}
    if not isDraw then
        for _, roll in ipairs(winners) do standing[roll] = UI.Colorize("führt", UI.Colors.Traded) end
    end
    for _, roll in ipairs(itemData.drawCandidates or tied) do
        standing[roll] = UI.Colorize("Gleichstand", UI.Colors.Trade)
    end
    return ranking, standing
end

---Finished rolls in the order that decided about winning.
---@param rolls roll[]
---@return roll[]
local function RankFinishedRolls(rolls)
    local _, _, ranking = Core.DecideRolls(rolls, #rolls, function(roll) return roll.wins end)
    return ranking
end

---Buttons of the loot master for the running roll.
local function AddRollControls(group, itemData, allRolled)
    local function addButton(text, width, onClick, highlight)
        local btn = CreateWidget("Button") --[[@as AceGUIButton]]
        btn:SetRelativeWidth(width)
        UI.CompactButton(btn)
        if highlight then
            UI.HighlightButton(btn, UI.Colors.Traded)
            text = UI.Colorize(text, { r = 1, g = 1, b = 1 })
        end
        btn:SetText(text)
        btn:SetCallback("OnClick", onClick)
        group:AddChild(btn)
    end

    if itemData.drawCandidates then
        addButton(UI.Colorize("Reroll", UI.Colors.Rolling), 0.99, function() ObisLootAddon:StartReroll() end)
        return
    end

    local canRemind = #ObisLootAddon:GetReminderNames() > 0
    if canRemind then
        addButton("Im Chat erinnern", 0.49, function() ObisLootAddon:RemindCandidates() end)
    end
    if ObisLootAddon:IsCountdownRunning() then
        addButton("Countdown abbrechen", canRemind and 0.50 or 0.99, function() ObisLootAddon:CancelCountdown() end)
    else
        addButton("Noch 10 Sekunden", canRemind and 0.50 or 0.99, function() ObisLootAddon:StartCountdown() end)
    end
    local hasNext = ObisLootAddon:GetNextItem() ~= nil
    addButton("Roll beenden", hasNext and 0.49 or 0.99, function() ObisLootAddon:StopCurrentRoll() end, allRolled)
    if hasNext then
        addButton("Beenden & nächstes Item", 0.50, function() ObisLootAddon:StopAndStartNext() end, allRolled)
    end
end

local function CreateRollingRow(itemLink, itemData)
    local group = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    -- Item label + rolling indicator
    AddItemLabel(group, itemLink, 0.50)

    local isReroll = ObisLootAddon.rerollArchive and ObisLootAddon.rerollArchive[itemLink]
    local poolEntry = ObisLootAddon.lootPool[itemLink]
    if poolEntry and not itemData.drawCandidates and ObisLootAddon.rolledItem ~= itemLink then
        local updateButtons = AddSelectionButtons(group, itemLink, poolEntry)
        preSelectionRows[itemLink] = function()
            updateButtons()
            ObisLootAddon:UpdateBossPanel()  -- the candidates changed too
        end
    else
        local statusLabel = CreateWidget("Label") --[[@as AceGUILabel]]
        statusLabel:SetRelativeWidth(0.49)
        if itemData.drawCandidates then
            statusLabel:SetText(UI.Colorize("Unentschieden", UI.Colors.TradeOOR))
        else
            statusLabel:SetText(UI.Colorize(isReroll and "Reroll läuft" or "Würfeln läuft", UI.Colors.Rolling))
        end
        group:AddChild(statusLabel)
    end

    local rolls, standing = GetStanding(itemData)

    -- Progress: only the loot master knows who could use the item
    local progressLabel = CreateWidget("Label") --[[@as AceGUILabel]]
    progressLabel:SetFullWidth(true)
    local allRolled = false
    if ObisLootAddon:IsManager() and not itemData.drawCandidates then
        local candidates = ObisLootAddon:GetCandidates(itemLink)
        local waiting = Core.FindWaiting(candidates, rolls)
        local rolledCount = #candidates - #waiting
        local text = rolledCount .. " von " .. #candidates .. " möglichen gewürfelt"
        if #rolls > rolledCount then text = text .. " · " .. (#rolls - rolledCount) .. " weitere" end
        text = UI.Colorize(text, UI.Colors.TextDim)
        if #waiting > 0 then
            text = text .. "\n" .. UI.Colorize("Noch nicht: ", UI.Colors.Rolling) .. (CandidateNames(waiting))
        end
        allRolled = #rolls > 0 and #waiting == 0
        if allRolled then
            text = UI.Colorize("Alle mit möglichem Upgrade haben gewürfelt", UI.Colors.Traded) .. "  " .. text
        end
        local invalid, absent = {}, {}
        for guid, max in pairs(ObisLootAddon.invalidRolls or {}) do
            local player = ObisLootAddon:GetPlayer(guid)
            if player and max then
                table.insert(invalid, player:GetColoredName() .. " (1-" .. max .. ")")
            elseif player then
                table.insert(absent, player:GetColoredName())
            end
        end
        if #invalid > 0 then
            table.sort(invalid)
            text = text .. "\n" .. UI.Colorize("Falscher Bereich: ", UI.Colors.TradeOOR) .. table.concat(invalid, ", ")
        end
        if #absent > 0 then
            table.sort(absent)
            text = text .. "\n" .. UI.Colorize("Beim Drop nicht dabei: ", UI.Colors.TradeOOR) .. table.concat(absent, ", ")
        end
        progressLabel:SetText(text)
    else
        progressLabel:SetText(UI.Colorize(#rolls .. " gewürfelt", UI.Colors.TextDim))
    end
    group:AddChild(progressLabel)

    -- Above the rolls: reachable without scrolling in a small window
    if ObisLootAddon:IsManager() then AddRollControls(group, itemData, allRolled) end

    -- Scrollable rolls area
    local rollScroll = CreateWidget("ScrollFrame") --[[@as AceGUIScrollFrame]]
    rollScroll:SetLayout("List")
    rollScroll:SetFullWidth(true)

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
            local tierHeader = CreateWidget("Label") --[[@as AceGUILabel]]
            tierHeader:SetFullWidth(true)
            tierHeader:SetText(UI.Colorize(tier.label, tier.color))
            rollScroll:AddChild(tierHeader)

            for _, roll in ipairs(tierRolls) do
                local rollLabel = CreateWidget("Label") --[[@as AceGUILabel]]
                rollLabel:SetFullWidth(true)
                rollLabel:SetText("  " .. RollText(roll,
                    itemData.drawCandidates and roll.wins or ObisLootAddon:GetWins(roll, itemData), standing[roll]))
                rollScroll:AddChild(rollLabel)
            end
        end
    end

    if #rolls == 0 then
        local waitLabel = CreateWidget("Label") --[[@as AceGUILabel]]
        waitLabel:SetFullWidth(true)
        waitLabel:SetText(UI.Colorize("  Warte auf Würfe...", UI.Colors.TextDim))
        rollScroll:AddChild(waitLabel)
    end

    -- As high as needed: one line per roll and tier
    rollScroll:SetHeight(math.min(170, 14 * (#rollScroll.children + 1)))
    group:AddChild(rollScroll)

    -- Reroll: expandable previous roll section
    if isReroll then
        local prevData = ObisLootAddon.rerollArchive[itemLink]
        local prevRolls = prevData and prevData.rolls or {}
        local isExpanded = expandedRerolls[itemLink]

        local prevCount = #prevRolls
        local prevBtn = CreateWidget("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
        prevBtn:SetFullWidth(true)

        local reason = ""
        if prevData and prevData.drawCandidates then
            reason = ", Gleichstand"
        end
        prevBtn:SetText((isExpanded and "  v " or "  > ") ..
            UI.Colorize("Vorheriger Wurf", UI.Colors.TextDim) ..
            UI.Colorize(" (" .. prevCount .. " Würfe" .. reason .. ")", UI.Colors.TextDim))
        prevBtn:SetCallback("OnClick", function()
            expandedRerolls[itemLink] = not expandedRerolls[itemLink]
            ObisLootAddon:UpdateBossPanel(true)
        end)
        group:AddChild(prevBtn)

        if isExpanded then
            for _, roll in ipairs(RankFinishedRolls(prevRolls)) do
                local rollLabel = CreateWidget("Label") --[[@as AceGUILabel]]
                rollLabel:SetFullWidth(true)
                rollLabel:SetText(UI.Colorize(
                    "    " .. ColoredNameOf(roll.player) .. "  " ..
                    (roll.rollArt == "mainspec" and "MS" or roll.rollArt == "offspec" and "OS" or "TMog") ..
                    " " .. roll.roll,
                    UI.Colors.TextDim))
                group:AddChild(rollLabel)
            end
        end
    end

    return group
end

-- ============================================================================
-- Item row: RESOLVED state (collapsed)
-- ============================================================================

local function CreateResolvedRow(itemLink, winner, itemData, isCurrent, copyLabel)
    local group = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    -- Item label with copy indicator for multi-drop items
    local displayLink = winner.variantLink or itemLink
    local extraText = copyLabel or ""
    if winner.variantLink and winner.variantLink ~= itemLink then
        extraText = extraText .. " *"
    end
    AddItemLabel(group, displayLink, 0.31, extraText)

    local isManager = ObisLootAddon:IsManager()
    local coloredName = ColoredNameOf(winner.player)

    if isManager and isCurrent then
        -- Editable winner dropdown
        local playerDD = CreateWidget("Dropdown") --[[@as AceGUIDropdown]]
        playerDD:SetRelativeWidth(0.27)
        playerDD:SetText(coloredName)
        FillWithMembersOnHover(playerDD, REMOVE_WINNER, UI.Colorize("Gewinner entfernen", UI.Colors.TradeOOR))
        playerDD:SetCallback("OnValueChanged", function(_, _, guid)
            local newPlayer = guid ~= REMOVE_WINNER and ObisLootAddon:GetPlayer(guid) or nil
            if newPlayer or guid == REMOVE_WINNER then
                ObisLootAddon:ChangeWinner(itemLink, winner, newPlayer)
            end
        end)

        group:AddChild(playerDD)

        -- Roll art dropdown
        local rollArtDD = CreateWidget("Dropdown") --[[@as AceGUIDropdown]]
        rollArtDD:SetRelativeWidth(0.19)
        rollArtDD:SetList(ROLL_ART_LABELS)
        for i, art in ipairs(ROLL_ART_LIST) do
            if art == winner.rollArt then
                rollArtDD:SetValue(i)
                -- Also show the winning roll; manually assigned winners have none
                if (winner.roll or 0) > 0 then
                    rollArtDD:SetText(ROLL_ART_LABELS[i] .. " " .. winner.roll)
                end
                break
            end
        end
        rollArtDD:SetCallback("OnValueChanged", function(_, _, index)
            winner.rollArt = ROLL_ART_LIST[index]
            ObisLootAddon:SaveId()
            ObisLootAddon:BroadcastWinners(itemLink)
        end)
        group:AddChild(rollArtDD)
    else
        -- Read-only winner + badge
        local winnerLabel = CreateWidget("Label") --[[@as AceGUILabel]]
        winnerLabel:SetRelativeWidth(0.27)
        winnerLabel:SetText(coloredName)
        group:AddChild(winnerLabel)

        local badgeLabel = CreateWidget("Label") --[[@as AceGUILabel]]
        badgeLabel:SetRelativeWidth(0.19)
        badgeLabel:SetText(UI.FormatRollBadge(winner.roll, winner.rollArt))
        group:AddChild(badgeLabel)
    end

    -- Trade status / button
    if isManager and isCurrent then
        local traded = ObisLootAddon:IsTraded(itemLink, winner.player.guid, winner)
        if traded then
            local tradedLabel = CreateWidget("Label") --[[@as AceGUILabel]]
            tradedLabel:SetRelativeWidth(0.17)
            tradedLabel:SetJustifyH("CENTER")
            tradedLabel:SetText(UI.Colorize("Übergeben", UI.Colors.Traded))
            group:AddChild(tradedLabel)
        else
            local tradeBtn = CreateWidget("Button") --[[@as AceGUIButton]]
            tradeBtn:SetRelativeWidth(0.17)
            UI.CompactButton(tradeBtn)
            tradeBtn:SetText(TradeButtonText(ObisLootAddon:IsInTradeRange(winner.player.name)))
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
        if traded or isCurrent then
            local tradedLabel = CreateWidget("Label") --[[@as AceGUILabel]]
            tradedLabel:SetRelativeWidth(0.17)
            tradedLabel:SetText(traded and UI.Colorize("Übergeben", UI.Colors.Traded)
                or UI.Colorize("Offen", UI.Colors.TextDim))
            group:AddChild(tradedLabel)
        end
    end

    -- Detail container for expand/collapse (avoids full panel rebuild)
    local detailGroup = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    detailGroup:SetFullWidth(true)
    detailGroup:SetLayout("List")

    local function fillRollDetail()
        detailGroup:ReleaseChildren()
        if not itemData.rolls or #itemData.rolls == 0 then return end

        if isManager and isCurrent then
            local postBtn = CreateWidget("Button") --[[@as AceGUIButton]]
            postBtn:SetWidth(170)
            postBtn:SetText("Würfe im Chat posten")
            UI.CompactButton(postBtn)
            postBtn:SetCallback("OnClick", function() ObisLootAddon:PrintListInChat(itemLink) end)
            detailGroup:AddChild(postBtn)
        end

        local sortedRolls = RankFinishedRolls(itemData.rolls)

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
                local tierHeader = CreateWidget("Label") --[[@as AceGUILabel]]
                tierHeader:SetFullWidth(true)
                tierHeader:SetText("  " .. UI.Colorize(tier.label, tier.color))
                detailGroup:AddChild(tierHeader)

                for _, roll in ipairs(tierRolls) do
                    local rollLabel = CreateWidget("Label") --[[@as AceGUILabel]]
                    rollLabel:SetFullWidth(true)
                    rollLabel:SetText("    " .. RollText(roll, roll.wins))
                    detailGroup:AddChild(rollLabel)
                end
            end
        end
    end

    -- Expand/collapse button for roll details (all users)
    local expandBtn = CreateWidget("Button") --[[@as AceGUIButton]]
    expandBtn:SetRelativeWidth(0.05)
    UI.CompactButton(expandBtn)
    expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
    expandBtn:SetCallback("OnClick", function()
        expandedItems[itemLink] = not expandedItems[itemLink]
        expandBtn:SetText(expandedItems[itemLink] and "^" or "v")
        if expandedItems[itemLink] then
            fillRollDetail()
        else
            detailGroup:ReleaseChildren()
        end
        UI.LayoutRow(group)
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
    local group = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    group:SetFullWidth(true)
    group:SetLayout("Flow")

    local countText = itemData.count and itemData.count > 1 and (" x" .. itemData.count) or ""
    local isEditable = ObisLootAddon:IsManager() and isCurrent
    AddItemLabel(group, itemLink, isEditable and 0.37 or 0.50, countText)

    if isEditable then
        -- Manual assignment controls
        local manualRollArt = CreateWidget("Dropdown") --[[@as AceGUIDropdown]]
        manualRollArt:SetRelativeWidth(0.16)
        manualRollArt:SetList({ "MS", "OS", "TMog" })
        manualRollArt:SetValue(1)
        group:AddChild(manualRollArt)

        local manualPlayer = CreateWidget("Dropdown") --[[@as AceGUIDropdown]]
        manualPlayer:SetRelativeWidth(0.26)
        manualPlayer:SetText(UI.Colorize("Zuweisen", UI.Colors.TextDim))
        FillWithMembersOnHover(manualPlayer)
        manualPlayer:SetCallback("OnValueChanged", function(_, _, guid)
            local player = ObisLootAddon:GetPlayer(guid)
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
            ObisLootAddon:UpdateBossPanel(true)
        end)
        group:AddChild(manualPlayer)

        -- Roll start button
        local isRolling = ObisLootAddon.currentItem == itemLink
        if isRolling then
            local label = CreateWidget("Label") --[[@as AceGUILabel]]
            label:SetText(UI.Colorize("Würfeln läuft", UI.Colors.Rolling))
            label:SetRelativeWidth(0.20)
            group:AddChild(label)
        else
            local rollBtn = CreateWidget("Button") --[[@as AceGUIButton]]
            rollBtn:SetText("Roll starten")
            rollBtn:SetRelativeWidth(0.20)
            UI.CompactButton(rollBtn)
            rollBtn:SetDisabled(ObisLootAddon:IsRolling())
            rollBtn:SetCallback("OnClick", function()
                if not ObisLootAddon:CanStartRoll() then return end
                -- The normal roll start also tells the addons of the others
                itemData.drawCandidates, itemData.rerollCandidates = nil, nil
                ObisLootAddon.lootPool[itemLink] = {
                    rollIDs = {},
                    count = math.max(1, (itemData.count or 1) - #itemData.gewinner),
                    preSelections = {},
                    isToken = itemData.isToken,
                }
                ObisLootAddon:StartLootRoll(itemLink)
            end)
            group:AddChild(rollBtn)
        end
    else
        local label = CreateWidget("Label") --[[@as AceGUILabel]]
        if ObisLootAddon.currentItem == itemLink then
            label:SetText(UI.Colorize("Würfeln läuft", UI.Colors.Rolling))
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

local reportedRowErrors = {}  -- errors already passed to the error handler

---Build an item row. If that fails, release the half-built widgets, report the
---error once and show a placeholder, so one bad item cannot break the panel.
local function BuildRowSafely(itemLink, itemData, isCurrent)
    createdWidgets = {}
    local tradeButtonCount = #tradeButtons
    local ok, result = pcall(CreateItemRow, itemLink, itemData, isCurrent)
    local created = createdWidgets
    createdWidgets = nil
    if ok then return result end

    for i = #tradeButtons, tradeButtonCount + 1, -1 do tradeButtons[i] = nil end
    -- Releasing a container releases its children, so only release the roots.
    -- (widget.parent is no help: AceGUI keeps it on pooled widgets.)
    local isChild = {}
    for _, widget in ipairs(created) do
        for _, child in ipairs(widget.children or {}) do isChild[child] = true end
    end
    for _, widget in ipairs(created) do
        if not isChild[widget] then AceGUI:Release(widget) end
    end

    local message = tostring(result)
    if not reportedRowErrors[message] then
        reportedRowErrors[message] = true
        geterrorhandler()("ObisLootAddon: " .. message)
    end
    local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
    label:SetFullWidth(true)
    label:SetText(itemLink .. "  " .. UI.Colorize("Anzeigefehler", UI.Colors.TradeOOR))
    return label
end

-- ============================================================================
-- Boss section (collapsible in history mode)
-- ============================================================================

---Whether an item still has to be rolled
local function IsPending(itemLink)
    return ObisLootAddon.lootPool[itemLink] ~= nil or ObisLootAddon.currentItem == itemLink
end

---Number of won items that the loot master still has to hand out
local function CountUntraded(items)
    local count = 0
    local myGuid = UnitGUID("player")
    local function countItem(itemLink, data)
        for _, winner in ipairs(data.gewinner or {}) do
            local guid = winner.player.guid
            if guid ~= myGuid and not ObisLootAddon:IsTraded(itemLink, guid, winner) then
                count = count + 1
            end
        end
    end
    -- Broken items are reported by BuildRowSafely and must not break the header
    for itemLink, data in pairs(items) do pcall(countItem, itemLink, data) end
    return count
end

local function AddBossSection(scroll, bossName, items, itemOrder, isCurrent, defaultExpanded)
    -- Boss heading
    local headerGroup = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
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
    local isExpanded = expandedBosses[bossKey]
    if isExpanded == nil then isExpanded = defaultExpanded end

    local arrow = isExpanded and "v " or "> "
    local countText = itemCount .. " Items · " .. resolvedCount .. " vergeben"
    if isCurrent and ObisLootAddon:IsManager() then
        local untraded = CountUntraded(items)
        if untraded > 0 then countText = countText .. " · " .. untraded .. " zu übergeben" end
    end
    bossLabel:SetFullWidth(true)
    bossLabel:SetText(UI.Colorize(arrow .. (bossName or "Ohne Boss"), { r = 1, g = 1, b = 1 }) ..
        "  " .. UI.Colorize(countText, UI.Colors.TextDim))
    bossLabel:SetFontObject(GameFontNormal)
    bossLabel:SetJustifyH("LEFT")

    -- Items container (avoids full panel rebuild on boss toggle)
    local itemsGroup = CreateWidget("SimpleGroup") --[[@as AceGUISimpleGroup]]
    itemsGroup:SetFullWidth(true)
    itemsGroup:SetLayout("List")

    local function fillBossItems()
        itemsGroup:ReleaseChildren()

        local function addItem(itemLink, data)
            if type(itemLink) ~= "string" then return end

            local result = BuildRowSafely(itemLink, data, isCurrent)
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

    bossLabel:SetCallback("OnClick", function()
        expandedBosses[bossKey] = not isExpanded
        -- Full rebuild: keeps sibling boss sections from being mis-sized
        -- by an empty itemsGroup container after List layout. Scroll
        -- position is preserved by UpdateBossPanel.
        ObisLootAddon:UpdateBossPanel(true)
    end)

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
        local boss = data.bossName or "Ohne Boss"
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

---Add all bosses of a raid: open loot first, then the newest boss first.
---@param scroll AceGUIScrollFrame
---@param id id
---@param isCurrent boolean
---@param collapseDone boolean collapse bosses without anything left to do
local function AddBossSections(scroll, id, isCurrent, collapseDone)
    local bosses, bossOrder, itemOrder = GroupItemsByBoss(id)

    local function hasPending(bossName)
        if not isCurrent then return false end
        for itemLink in pairs(bosses[bossName]) do
            if IsPending(itemLink) then return true end
        end
        return false
    end

    -- The item being rolled goes to the top, with its boss
    local activeItem = isCurrent and (ObisLootAddon.currentItem or ObisLootAddon.remoteRoll) or nil
    local ordered = Core.OrderBosses(bossOrder, hasPending)
    for i, bossName in ipairs(ordered) do
        if activeItem and bosses[bossName][activeItem] then
            table.insert(ordered, 1, table.remove(ordered, i))
            break
        end
    end

    for _, bossName in ipairs(ordered) do
        local bossItems = bosses[bossName]
        local bossItemOrder = {}
        for _, link in ipairs(itemOrder or {}) do
            if bossItems[link] then
                local position = link == activeItem and 1 or #bossItemOrder + 1
                table.insert(bossItemOrder, position, link)
            end
        end
        local expanded = not collapseDone or hasPending(bossName)
            or (ObisLootAddon:IsManager() and CountUntraded(bossItems) > 0)
        AddBossSection(scroll, bossName, bossItems, bossItemOrder, isCurrent, expanded)
    end
end

-- ============================================================================
-- Active mode: current boss loot
-- ============================================================================

---Button to pass on everything the player has not chosen yet.
local function AddPassButton(scroll)
    local function countUndecided()
        return #Core.FindUndecided(ObisLootAddon.lootPool, ObisLootAddon.currentId.items,
            UnitGUID("player"), ObisLootAddon.rolledItem)
    end
    if countUndecided() < 2 then return end  -- a single item has its own button

    local btn = CreateWidget("Button") --[[@as AceGUIButton]]
    btn:SetFullWidth(true)
    UI.CompactButton(btn)
    btn:SetCallback("OnClick", function() ObisLootAddon:PassRemaining() end)
    updatePassButton = function()
        local count = countUndecided()
        btn:SetText("Rest passen (" .. count .. ")")
        btn:SetDisabled(count == 0)
    end
    updatePassButton()
    scroll:AddChild(btn)
end

local function BuildActiveContent(scroll)
    local id = ObisLootAddon.currentId
    if not id or not next(id.items) then
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        label:SetFullWidth(true)
        label:SetText(UI.Colorize("Kein aktiver Loot.", UI.Colors.TextDim))
        scroll:AddChild(label)
        return
    end

    AddPassButton(scroll)
    AddBossSections(scroll, id, true, true)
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

            AddBossSections(scroll, ObisLootAddon.currentId, true, false)
        end

        -- Past raids
        for _, histRaidId in ipairs(Core.SortedRaidIds(ObisLootCharDB.History or {})) do
            local histId = ObisLootCharDB.History[histRaidId]
            if histRaidId ~= (ObisLootAddon.currentId.raidId or "") and next(histId.items) then
                local raidHeading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
                raidHeading:SetText(histRaidId)
                raidHeading:SetFullWidth(true)
                scroll:AddChild(raidHeading)

                AddBossSections(scroll, histId, false, false)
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
        label:SetText(UI.Colorize("Keine Items in diesem Raid.", UI.Colors.TextDim))
        scroll:AddChild(label)
        return
    end

    AddBossSections(scroll, id, isCurrent, false)
end

-- ============================================================================
-- Public API
-- ============================================================================

local REBUILD_DELAY = 0.1  -- seconds
local pendingRebuild = nil  -- token of the scheduled rebuild
local pendingImmediate = false

---Request a rebuild of the panel. Many updates arrive at once (rolls,
---pre-selections, sync messages), so they are combined into one rebuild.
---@param immediate boolean? rebuild on the next frame; use it for the player's own clicks
function ObisLootAddon:UpdateBossPanel(immediate)
    if pendingRebuild and (pendingImmediate or not immediate) then return end
    local token = {}
    pendingRebuild, pendingImmediate = token, immediate or false
    C_Timer.After(immediate and 0 or REBUILD_DELAY, function()
        if pendingRebuild ~= token then return end  -- replaced by an immediate one
        pendingRebuild = nil
        ObisLootAddon:RebuildBossPanel()
    end)
end

---Full rebuild of the panel content. Use UpdateBossPanel unless it must be immediate.
function ObisLootAddon:RebuildBossPanel()
    -- Auto-open panel when loot arrives and panel is not yet shown
    local hasActiveLoot = next(self.lootPool) ~= nil or self.currentItem ~= nil
    if not hasActiveLoot then
        -- Loot cycle ended: allow next cycle to auto-open again
        userDismissedPanel = false
    end
    if not PanelFrame then
        if hasActiveLoot and not userDismissedPanel and not inFight then
            self:ToggleBossPanel()
        end
        return
    end

    if openDropdown then
        rebuildWaiting = true
        return
    end

    -- Reset range ticker state
    StopRangeTicker()
    tradeButtons = {}
    preSelectionRows = {}
    updatePassButton = nil

    -- Save scroll position before rebuild
    if currentScroll and currentScroll.localstatus then
        savedScrollValue = currentScroll.localstatus.scrollvalue or 0
    end

    -- A new roll is shown at the top
    local rollingItem = self.currentItem or self.remoteRoll
    if rollingItem and rollingItem ~= lastRollingItem then savedScrollValue = 0 end
    lastRollingItem = rollingItem

    contentWrapper:ReleaseChildren()

    local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
    scroll:SetLayout("List")
    scroll:SetFullWidth(true)
    scroll:SetFullHeight(true)

    -- Attach before filling: if building the content fails, the next rebuild can
    -- still release these widgets. WoW never frees frames, so detached widgets
    -- would leak on every rebuild. Layout runs once after all rows are added.
    contentWrapper:AddChild(scroll)
    currentScroll = scroll
    scroll:PauseLayout()

    if hasActiveLoot then
        BuildActiveContent(scroll)
    else
        -- History mode: embed raid selector at top of scroll content
        local historyDropdown = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
        historyDropdown:SetFullWidth(true)
        HoldRebuildWhileOpen(historyDropdown)

        local historyList = {}
        local historyOrder = {}
        historyList["__ALL__"] = "Alle Raids"
        table.insert(historyOrder, "__ALL__")
        if self.currentId.raidId then
            historyList[self.currentId.raidId] = self.currentId.raidId .. " (aktuell)"
            table.insert(historyOrder, self.currentId.raidId)
        end
        for _, raidId in ipairs(Core.SortedRaidIds(ObisLootCharDB.History or {})) do
            if raidId ~= (self.currentId.raidId or "") then
                historyList[raidId] = raidId
                table.insert(historyOrder, raidId)
            end
        end
        historyDropdown:SetList(historyList, historyOrder)
        -- Default to the current or newest week: "all raids" builds every saved item
        if not selectedRaidId or not historyList[selectedRaidId] then
            selectedRaidId = historyOrder[2] or "__ALL__"
        end
        historyDropdown:SetValue(selectedRaidId)

        historyDropdown:SetCallback("OnValueChanged", function(_, _, raidId)
            selectedRaidId = raidId
            savedScrollValue = 0
            currentScroll = nil
            ObisLootAddon:UpdateBossPanel(true)
        end)

        scroll:AddChild(historyDropdown)
        BuildHistoryContent(scroll, selectedRaidId)
    end

    UI.SetLayoutPaused(scroll, false)
    UI.LayoutRows(scroll)

    -- Restore scroll position now, and again after the layout has settled
    if savedScrollValue > 0 then
        local scrollValue = savedScrollValue
        local function restoreScroll()
            if currentScroll ~= scroll then return end
            scroll:SetScroll(scrollValue)
            scroll:FixScroll()
        end
        restoreScroll()
        C_Timer.After(0, restoreScroll)
    end

    -- Start range ticker if there are trade buttons
    if #tradeButtons > 0 then
        StartRangeTicker()
    end
end

---Show changed pre-selections of one item. Only touches its row if it is visible,
---because a full rebuild for every choice of every raid member is slow.
---@param itemLink string
function ObisLootAddon:UpdatePreSelection(itemLink)
    local update = preSelectionRows[itemLink]
    if update then update() else self:UpdateBossPanel() end
    if updatePassButton then updatePassButton() end
end

---Show new inspect results. Rows with pending items are refreshed in place.
function ObisLootAddon:RefreshCandidates()
    for _, update in pairs(preSelectionRows) do update() end
    if self.currentItem then self:RefreshRollDisplay() end
end

---Update an open panel without opening it.
---Called on each incoming CHAT_MSG_SYSTEM roll message.
function ObisLootAddon:RefreshRollDisplay(immediate)
    if PanelFrame then
        self:UpdateBossPanel(immediate)
    end
end

---Open the panel, or update it if it is open.
function ObisLootAddon:ShowBossPanel()
    if PanelFrame then self:UpdateBossPanel(true) else self:ToggleBossPanel() end
end

---Whether new loot does not open the panel: the player closed it, or is in a fight.
---@return boolean
function ObisLootAddon:IsPanelKeptClosed()
    return not PanelFrame and (userDismissedPanel or inFight)
end

---Reset the dismissed flag so the next loot cycle can auto-open the panel.
---Called on new boss kill (`ENCOUNTER_END`).
function ObisLootAddon:ResetPanelDismissed()
    userDismissedPanel = false
end

---Close the panel for the duration of a boss fight.
function ObisLootAddon:HidePanelForFight()
    inFight = true
    if not PanelFrame then return end
    local dismissed = userDismissedPanel
    self:ToggleBossPanel()
    userDismissedPanel = dismissed  -- closing it here is not the user's decision
    reopenAfterFight = true
end

---Show the panel again if a boss fight closed it.
function ObisLootAddon:RestorePanelAfterFight()
    inFight = false
    if reopenAfterFight and not PanelFrame then self:ToggleBossPanel() end
    reopenAfterFight = false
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
    selectedRaidId = nil
    savedScrollValue = 0
    currentScroll = nil

    PanelFrame = CreatePanelFrame()

    -- Persistent content wrapper
    contentWrapper = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
    contentWrapper:SetLayout("Fill")
    contentWrapper:SetFullWidth(true)
    contentWrapper:SetFullHeight(true)
    PanelFrame:AddChild(contentWrapper)

    self:RebuildBossPanel()
end

-- Aliases for backward compatibility during migration
ObisLootAddon.ToggleMainFrame = ObisLootAddon.ToggleBossPanel
ObisLootAddon.UpdateLootPopup = ObisLootAddon.UpdateBossPanel
ObisLootAddon.UpdateRollDisplay = ObisLootAddon.RefreshRollDisplay
ObisLootAddon.ToggleLootPopup = ObisLootAddon.ToggleBossPanel
