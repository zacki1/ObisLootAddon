--- Events.lua - Event handlers, chat message processing, and slash commands
--- Bridges Core.lua (pure logic) with WoW API calls.

local Core = ObisLootAddon.Core
local IsRecording = false

---Resolve the current player's name for raid roster comparison
local myName = nil

---Check if the current player is a raid manager (leader or assist)
---@return boolean
local function IsPlayerManager()
    if not myName then myName = UnitName("player") end
    for i = 1, 40 do
        local name, rank = GetRaidRosterInfo(i)
        if name and Ambiguate(name, "none") == myName then
            return Core.IsManager(rank)
        end
    end
    return false
end

---Public permission check for UI files
---@return boolean
function ObisLootAddon:IsManager()
    return IsPlayerManager() or ObisLootCharDB.isLootMaster
end

local COUNTDOWN_SECONDS = 10
local countdown = nil  -- token of the running countdown

---Stop the current roll: determine winners, save, clean up state.
---On a draw, keeps the item active so `/ola reroll` can be used.
---@return "resolved"|"draw"|"error"|nil status nil if no roll was running
function ObisLootAddon:StopCurrentRoll()
    if not self.currentItem or not self.currentId.items[self.currentItem] then
        self:Print("Es läuft kein Roll.")
        return
    end
    countdown = nil
    self.invalidRolls = {}
    local status = self:ErgebnisseAusgeben()
    self:SaveId()
    if status == "draw" then
        -- Draw: leave item active for reroll; keep CHAT_MSG_SYSTEM registered
        self:UpdateBossPanel(true)
        return status
    end
    self:UnregisterEvent("CHAT_MSG_SYSTEM")
    local stoppedItem = self.currentItem
    self.currentItem = nil
    self:RemoveFromLootPool(stoppedItem)
    return status
end

---The item "Beenden & nächstes Item" would start.
---@return string? itemLink
function ObisLootAddon:GetNextItem()
    if not self.currentItem then return nil end
    local items = self.currentId.items
    return Core.FindNextItem(self.currentId.dropOrder or {},
        function(link) return items[link] and items[link].bossName end,
        function(link) return self.lootPool[link] ~= nil and items[link] ~= nil end,
        self.currentItem)
end

---End the current roll and start the next item. A draw has to be rerolled first.
function ObisLootAddon:StopAndStartNext()
    local nextItem = self:GetNextItem()
    local status = self:StopCurrentRoll()
    if nextItem and status and status ~= "draw" then self:StartLootRoll(nextItem) end
end

---@return boolean
function ObisLootAddon:IsCountdownRunning()
    return countdown ~= nil
end

---Announce the end of the roll in raid chat and end it when the time is up.
function ObisLootAddon:StartCountdown()
    if not self:IsManager() or not self:IsRolling() or countdown then return end
    local token, itemLink = {}, self.currentItem
    countdown = token
    SendChatMessage("Noch " .. COUNTDOWN_SECONDS .. " Sekunden für: " .. itemLink, "RAID")
    C_Timer.After(COUNTDOWN_SECONDS, function()
        if countdown == token and self:IsRolling() and self.currentItem == itemLink then self:StopCurrentRoll() end
    end)
    self:UpdateBossPanel(true)
end

function ObisLootAddon:CancelCountdown()
    if not countdown then return end
    countdown = nil
    SendChatMessage("Countdown abgebrochen, der Roll läuft weiter.", "RAID")
    self:UpdateBossPanel(true)
end

local CHAT_LIMIT = 255

---Send a text about an item to the raid. Item links alone can take most of the
---limit of a message, so the rest only goes into the same message if it fits.
---@param head string
---@param rest string[] messages after the head
---@param separator string
function ObisLootAddon:SendRaidText(head, rest, separator)
    if #rest == 1 and #head + #separator + #rest[1] <= CHAT_LIMIT then
        SendChatMessage(head .. separator .. rest[1], "RAID")
        return
    end
    SendChatMessage(head, "RAID")
    for _, message in ipairs(rest) do SendChatMessage(message, "RAID") end
end

local REMINDER_COOLDOWN = 10
local lastReminder = -REMINDER_COOLDOWN

---Raid members who could use the rolled item and have not rolled yet. Players
---whose gear is not inspected yet are left out, they may not need it at all.
---@return string[] names
function ObisLootAddon:GetReminderNames()
    local itemData = self.currentId.items[self.currentItem]
    local names = {}
    if not itemData then return names end
    for _, candidate in ipairs(Core.FindWaiting(self:GetCandidates(self.currentItem), itemData.rolls)) do
        local player = not candidate.unknown and self:GetPlayer(candidate.guid)
        if player then table.insert(names, player.name) end
    end
    return names
end

---Name the players in raid chat who have not rolled and could upgrade.
function ObisLootAddon:RemindCandidates()
    if not self:IsManager() or not self:IsRolling() then return end
    local names = self:GetReminderNames()
    if #names == 0 then return end
    if GetTime() - lastReminder < REMINDER_COOLDOWN then
        self:Print("Die letzte Erinnerung ist erst ein paar Sekunden her.")
        return
    end
    lastReminder = GetTime()
    self:SendRaidText("Mögliches Upgrade " .. self.currentItem, Core.PackNames(names, CHAT_LIMIT), ": ")
end

---Parse a roll system message and resolve the player
---@param text string
---@return roll?
local function ParseRollMessage(text)
    local parsed = Core.ParseRollText(text, ObisLootAddon.ROLL_PATTERN)
    if not parsed then return nil end
    local player = ObisLootAddon:GetPlayer(parsed.name)
    if not player then return nil end
    return {
        player  = player,
        roll    = parsed.rollValue,
        rollArt = parsed.rollArt,
    }
end

---Reroll the current item. After a draw only the tied players may roll again;
---otherwise everyone can.
function ObisLootAddon:StartReroll()
    local itemLink = self.currentItem
    if not itemLink then
        self:Print("Kein aktives Item für Reroll.")
        return
    end
    countdown = nil
    SendChatMessage("Reroll für: " .. itemLink, "RAID")
    local origItem = self.currentId.items[itemLink]
    self.rerollArchive[itemLink] = origItem
    self.currentId.items[itemLink] = {
        count = origItem.count,
        gewinner = origItem.gewinner,
        rolls = {},
        isToken = origItem.isToken,
        bossName = origItem.bossName,
        difficulty = origItem.difficulty,
        variants = origItem.variants,
        traded = origItem.traded,
        present = origItem.present,
        rerollCandidates = origItem.drawCandidates or origItem.rerollCandidates,
    }
    self:RegisterEvent("CHAT_MSG_SYSTEM")
    self.invalidRolls = {}

    -- Let the tied players roll their choice again, including ourselves
    local tied = self.currentId.items[itemLink].rerollCandidates
    self:BroadcastRollStart(itemLink, tied)
    self.rolledItem = nil
    if tied and not Core.IsRerollEligible(UnitGUID("player"), tied) then self.rolledItem = itemLink end
    self:ExecuteAutoRoll(itemLink)
    self:UpdateBossPanel()
end

---Only count wins of the same category if set tokens are handled separately.
---@param itemData item
---@return boolean? isToken
local function GetTokenFilter(itemData)
    if ObisLootCharDB.tokenHandling then return itemData.isToken end
end

---Earlier wins of a player that count for this roll.
---@param roll roll
---@param itemData item
---@return integer
function ObisLootAddon:GetWins(roll, itemData)
    return Core.GetCountWins(roll.player.guid, roll.rollArt, self.currentId.items, GetTokenFilter(itemData))
end

---Announce winners in raid chat and store results.
---@return "resolved"|"draw"|"error"
function ObisLootAddon:ErgebnisseAusgeben()
    local itemData = self.currentId.items[self.currentItem]
    table.sort(itemData.rolls, Core.SortRolls)
    local tokenFilter = GetTokenFilter(itemData)
    -- Keep the wins at this moment, they explain the result later
    for _, roll in ipairs(itemData.rolls) do roll.wins = self:GetWins(roll, itemData) end
    -- Copies already awarded (e.g. certain winners of a drawn roll) stay awarded
    local openCount = itemData.count - #itemData.gewinner
    local neueGewinner, tied = Core.ErmittleGewinner(itemData.rolls, openCount, self.currentId.items, tokenFilter)

    -- Assign variants to winners (best variant to highest-priority winner)
    if itemData.variants and #itemData.variants > 1 then
        Core.AssignVariantsToWinners(neueGewinner,
            Core.RemainingVariants(itemData.variants, itemData.gewinner, self.currentItem))
    end

    for _, win in ipairs(neueGewinner) do
        -- A copy: later changes of the winner must not change the recorded roll
        local entry = {}
        for key, value in pairs(win) do entry[key] = value end
        table.insert(itemData.gewinner, entry)
    end
    local poolEntry = self.lootPool[self.currentItem]
    if poolEntry then poolEntry.count = math.max(0, poolEntry.count - #neueGewinner) end

    for _, win in ipairs(neueGewinner) do
        local displayLink = win.variantLink or self.currentItem
        local msg = win.rollArt .. ": " .. win.player.name .. " hat mit " .. win.roll .. " gewonnen! " .. displayLink
        SendChatMessage(msg, "RAID")
    end

    if #tied > 0 then
        -- Remember who is tied: only they may take part in the reroll
        itemData.drawCandidates = tied
        local names = {}
        for i, roll in ipairs(tied) do names[i] = roll.player.name end
        SendChatMessage("Unentschieden zwischen " .. table.concat(names, ", ") .. "! Reroll folgt.", "RAID")
        return "draw"
    end

    if #itemData.rolls == 0 then
        if itemData.rerollCandidates then
            -- Nobody rerolled: the draw still stands
            itemData.drawCandidates = itemData.rerollCandidates
            SendChatMessage("Keine Reroll-Würfe, Unentschieden bleibt bestehen.", "RAID")
            return "draw"
        end
        SendChatMessage("Keine Würfe für " .. self.currentItem, "RAID")
        self:BroadcastWinners(self.currentItem, true)
        return "error"
    end

    itemData.drawCandidates = nil
    itemData.rerollCandidates = nil
    self:BroadcastWinners(self.currentItem, true)
    local uebrig = itemData.count - #itemData.gewinner
    if uebrig > 0 then
        self:Print(uebrig .. "x ohne Gewinner übrig: " .. self.currentItem)
    end
    return "resolved"
end

---Handle item links posted in raid chat (recording mode)
function ObisLootAddon:CHAT_MSG_RAID(event, msg, player)
    if not IsRecording then return end

    local itemLink, count = string.match(msg, "(|Hitem:[^|]+|h|r)%s*(%d*)")
    if not itemLink then return end

    if self.currentItem then
        Core.ErmittleGewinner(
            self.currentId.items[self.currentItem].rolls,
            self.currentId.items[self.currentItem].count,
            self.currentId.items
        )
        self:SaveId()
    end

    self.currentItem = itemLink
    count = tonumber(count) or 1
    if not self.currentId.items[itemLink] then
        self.currentId.items[itemLink] = { count = count, gewinner = {}, rolls = {}, bossName = self.lastBossName }
        if not self.currentId.dropOrder then self.currentId.dropOrder = {} end
        table.insert(self.currentId.dropOrder, itemLink)
    end
    self:Print("Neues Item aufgezeichnet: " .. itemLink .. (count > 1 and " x" .. count or ""))
    self:UpdateRollDisplay()
end

function ObisLootAddon:CHAT_MSG_RAID_LEADER(event, msg, player)
    self:CHAT_MSG_RAID(event, msg, player)
end

---Detect epic+ items from boss loot the moment they drop
function ObisLootAddon:START_LOOT_ROLL(_, rollID)
    if not IsInRaid() then return end

    -- Skip LFR (difficulty 7 = modern LFR, 17 = legacy LFR)
    local _, _, difficultyIndex = GetInstanceInfo()
    if difficultyIndex == 7 or difficultyIndex == 17 then return end

    local _, _, _, quality = GetLootRollItemInfo(rollID)
    local itemLink = GetLootRollItemLink(rollID)
    if not itemLink then return end
    if not Core.IsLootRelevant(quality, 4) then return end

    -- Copies and variants of the same boss kill share one entry. Drops of other
    -- difficulties have their own link and therefore their own entry.
    local items = self.currentId.items
    local key = itemLink
    if not self.lootPool[itemLink] then
        key = Core.FindGroupKey(Core.ExtractItemID(itemLink), items, self.lastBossName, difficultyIndex, self.lootPool)
            or itemLink
    end

    local variant = { link = itemLink, bonusCount = Core.CountBonusIDs(itemLink) }
    local existing = items[key]
    if not existing then
        items[key] = {
            count = 1,
            gewinner = {},
            rolls = {},
            bossName = self.lastBossName,
            difficulty = difficultyIndex,
            isToken = (self:IsSetItem(itemLink)),
            variants = { variant },
        }
        self:AppendDropOrder(key)
        self:Print("Boss-Loot erkannt: " .. itemLink)
    else
        if self.lootPool[key] then
            existing.count = existing.count + 1
        else
            -- Dropped again later in the week: keep earlier winners, reopen for the new copy
            existing.count = #existing.gewinner + 1
            existing.bossName = self.lastBossName
            existing.difficulty = difficultyIndex
            existing.drawCandidates = nil
            existing.rerollCandidates = nil
            self:AppendDropOrder(key)
        end
        if not existing.variants then existing.variants = {} end
        table.insert(existing.variants, variant)
        self:Print("Boss-Loot erkannt: " .. itemLink .. " x" .. existing.count)
    end
    -- Only these players can receive the item in a trade
    items[key].present = {}
    for _, member in ipairs(self:GetRaidMembers()) do items[key].present[member.guid] = true end
    self:SaveId()

    -- Delegate to LootManager for classification, auto-action, and loot pool
    self:HandleLootRoll(rollID, key)
end

---Put an item at the end of the display order.
---@param itemLink string
function ObisLootAddon:AppendDropOrder(itemLink)
    local order = self.currentId.dropOrder or {}
    self.currentId.dropOrder = order
    for i = #order, 1, -1 do
        if order[i] == itemLink then table.remove(order, i) end
    end
    table.insert(order, itemLink)
end

---Loot is distributed between fights: hide the panel during a boss fight
function ObisLootAddon:ENCOUNTER_START()
    if countdown then
        -- Nobody rolls during a fight
        countdown = nil
        self:Print("Countdown abgebrochen: Bosskampf gestartet.")
    end
    self:HidePanelForFight()
end

---Track boss name when encounter ends successfully
function ObisLootAddon:ENCOUNTER_END(_, _, encounterName, _, _, success)
    if success == 1 then
        self.lastBossName = encounterName
        -- New boss kill: allow panel to auto-open again for the fresh loot cycle
        self:ResetPanelDismissed()
    end
    self:RestorePanelAfterFight()
end

---Remember a roll with a wrong range, so the loot master can tell the player.
---@param msg string
---@param itemData item
function ObisLootAddon:NoteInvalidRoll(msg, itemData)
    local name, max = Core.ParseInvalidRoll(msg, self.ROLL_PATTERN)
    local player = name and not itemData.drawCandidates and self:GetPlayer(name)
    if not player or Core.HasAlreadyRolled(player.guid, itemData.rolls) then return end
    if itemData.rerollCandidates and not Core.IsRerollEligible(player.guid, itemData.rerollCandidates) then return end
    self.invalidRolls = self.invalidRolls or {}
    self.invalidRolls[player.guid] = max
    self:UpdateRollDisplay()
end

---Process incoming roll system messages
function ObisLootAddon:CHAT_MSG_SYSTEM(event, msg)
    local itemData = self.currentId.items[self.currentItem]
    if not itemData then return end

    local roll = ParseRollMessage(msg)
    if not roll then
        self:NoteInvalidRoll(msg, itemData)
        return
    end

    if Core.HasAlreadyRolled(roll.player.guid, itemData.rolls) then return end

    -- Draw already determined: ignore late rolls until the reroll starts
    if itemData.drawCandidates then return end
    -- Reroll after a draw: only the tied players may roll
    if itemData.rerollCandidates and
        not Core.IsRerollEligible(roll.player.guid, itemData.rerollCandidates) then return end

    if not Core.WasPresent(roll.player.guid, itemData) then
        self.invalidRolls = self.invalidRolls or {}
        self.invalidRolls[roll.player.guid] = false
        self:UpdateRollDisplay()
        return
    end

    table.insert(itemData.rolls, roll)
    if self.invalidRolls then self.invalidRolls[roll.player.guid] = nil end
    self:UpdateRollDisplay()
end

---Get the weekly reset ID for the current raid week.
---Uses WoW's weekly reset timer to group all raids within the same lockout week.
---Returns nil if not in a raid instance or if in LFR.
---@return string? weeklyId
local function GetWeeklyId()
    local zone, _, difficultyIndex = ObisLootAddon:GetInstanceInformation()
    if not zone then return nil end
    if difficultyIndex == 7 or difficultyIndex == 17 then return nil end

    local now = GetServerTime()
    local secondsUntilReset = C_DateAndTime.GetSecondsUntilWeeklyReset()
    local weekStart = Core.ComputeWeekStart(now, secondsUntilReset)
    return date("W-%Y-%m-%d", weekStart)
end

---Check if the weekly ID changed and switch to the new one if needed.
---Saves the old week to History, resumes or creates the new one.
---@return string? weeklyId
local function CheckAndUpdateWeeklyId()
    local weeklyId = GetWeeklyId()
    if not weeklyId then return nil end

    if ObisLootAddon.currentId.raidId ~= weeklyId then
        -- Save current if it has data
        if ObisLootAddon.currentId.raidId then
            ObisLootCharDB.History[ObisLootAddon.currentId.raidId] = ObisLootAddon.currentId
        end
        -- Resume existing or create new
        if ObisLootCharDB.History[weeklyId] then
            ObisLootAddon.currentId = ObisLootCharDB.History[weeklyId]
        else
            ObisLootAddon.currentId = {
                id = 0,
                raidId = weeklyId,
                items = {},
                rerollArchive = {},
                roster = {},
                dropOrder = {},
            }
        end
        ObisLootCharDB.Ids[0] = ObisLootAddon.currentId
        ObisLootAddon:SaveId()
        Core.PruneHistory(ObisLootCharDB.History, Core.HISTORY_WEEKS, weeklyId)
        -- Request winner data from managers
        if not ObisLootAddon:IsManager() then
            ObisLootAddon:RequestSync()
        end
    end
    return weeklyId
end

local function StateText(active)
    return active and "|cff00ff00aktiviert|r" or "|cffff0000deaktiviert|r"
end

---@param active boolean
function ObisLootAddon:SetLootMaster(active)
    -- Sending needs the permission, which a loot master without assist loses here
    if not active then self:BroadcastLootMaster(false) end
    ObisLootCharDB.isLootMaster = active
    if active then self:BroadcastLootMaster(true) end
    self:Print("Loot Master Modus " .. StateText(active))
    self:RefreshSettings()
    self:RefreshRollDisplay()
end

---@param active boolean
function ObisLootAddon:SetAutoPass(active)
    ObisLootCharDB.autoPass = active
    self:Print("Auto-Pass " .. StateText(active))
    self:RefreshSettings()
end

---@param active boolean
function ObisLootAddon:SetTokenHandling(active)
    ObisLootCharDB.tokenHandling = active
    self:Print("Set-Token Sonderbehandlung " .. StateText(active))
    self:RefreshSettings()
    self:RefreshRollDisplay()
end

---Track previous manager status to detect rank changes
local wasManager = false
local hasPrompted = false
local hasPromptedAutoPass = false

---Show a confirmation popup asking if the player wants to enable auto-pass
local function ShowAutoPassPrompt()
    if hasPromptedAutoPass then return end
    hasPromptedAutoPass = true
    StaticPopupDialogs["OBISLOOT_AUTOPASS_PROMPT"] = {
        text = "ObisLootAddon: Auto-Pass auf Items aktivieren?\n(Addon übernimmt die Loot-Verteilung)",
        button1 = "Ja",
        button2 = "Nein",
        OnAccept = function()
            ObisLootAddon:SetAutoPass(true)
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopup_Show("OBISLOOT_AUTOPASS_PROMPT")
end

---Show a confirmation popup asking if the player wants to enable loot master mode.
---If declined, chains into the auto-pass prompt.
local function ShowLootMasterPrompt()
    if hasPrompted then return end
    hasPrompted = true
    StaticPopupDialogs["OBISLOOT_LOOTMASTER_PROMPT"] = {
        text = "Du bist Raidleiter oder Assistent.\nMöchtest du den Loot Master Modus aktivieren?",
        button1 = "Ja",
        button2 = "Nein",
        OnAccept = function()
            ObisLootAddon:SetLootMaster(true)
        end,
        OnCancel = function()
            ShowAutoPassPrompt()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopup_Show("OBISLOOT_LOOTMASTER_PROMPT")
end

---Drop all state of the running loot cycle (pending items, active roll, rerolls).
local function ClearLootState()
    countdown = nil
    ObisLootAddon.remoteRoll, ObisLootAddon.rolledItem = nil, nil
    if not next(ObisLootAddon.lootPool) and not ObisLootAddon.currentItem then return end
    table.wipe(ObisLootAddon.lootPool)
    table.wipe(ObisLootAddon.rerollArchive)
    ObisLootAddon.currentItem = nil
    ObisLootAddon:UnregisterEvent("CHAT_MSG_SYSTEM")
    ObisLootAddon:UpdateBossPanel()
end

---Instance ID of the last raid, to notice when a different raid is entered
local lastRaidInstance = nil

---Update roster when group composition changes
function ObisLootAddon:GROUP_ROSTER_UPDATE()
    if not IsInRaid() then
        ClearLootState()
        -- Left raid: reset prompt state and disable loot master
        if wasManager then
            wasManager = false
            hasPrompted = false
            if ObisLootCharDB.isLootMaster then
                ObisLootCharDB.isLootMaster = false
                self:Print("Loot Master Modus |cffff0000deaktiviert|r (Raid verlassen)")
            end
        end
        hasPromptedAutoPass = false  -- also ask again next time if declined
        if ObisLootCharDB.autoPass then
            ObisLootCharDB.autoPass = false
            self:Print("Auto-Pass |cffff0000deaktiviert|r (Raid verlassen)")
        end
        self:RefreshSettings()
        return
    end

    local raidId = CheckAndUpdateWeeklyId()
    if not raidId then return end

    -- Track manager status for prompt gating
    local isManager = IsPlayerManager()
    wasManager = isManager

    local memberList = self:GetRaidMembers()
    for _, member in pairs(memberList) do
        self:AddToMainRoster(member)
        self:AddToCurrentId(member)
    end
    self:RefreshSettings()
end

---Re-check raid ID when the player enters a new zone/instance.
---Catches instance changes even when raid roster doesn't change.
function ObisLootAddon:ZONE_CHANGED_NEW_AREA()
    self.lastBossName = nil
    if not IsInRaid() then
        ClearLootState()
        -- Left raid: reset auto-pass
        hasPromptedAutoPass = false  -- also ask again next time if declined
        if ObisLootCharDB.autoPass then
            ObisLootCharDB.autoPass = false
            self:Print("Auto-Pass |cffff0000deaktiviert|r (Raid verlassen)")
        end
        self:RefreshSettings()
        return
    end
    -- Entering a different raid ends the loot cycle. Leaving and re-entering the
    -- same raid (e.g. after a wipe) must not drop pending items.
    local _, instanceType, _, _, _, _, _, instanceId = GetInstanceInfo()
    if instanceType == "raid" then
        if lastRaidInstance and lastRaidInstance ~= instanceId then ClearLootState() end
        lastRaidInstance = instanceId
    end
    CheckAndUpdateWeeklyId()

    -- Prompt when entering a non-LFR raid instance
    local _, _, difficultyIndex = GetInstanceInfo()
    if instanceType ~= "raid" or difficultyIndex == 7 or difficultyIndex == 17 then return end

    local isManager = IsPlayerManager()
    if isManager and not ObisLootCharDB.isLootMaster then
        ShowLootMasterPrompt()
    elseif not isManager and not ObisLootCharDB.autoPass then
        ShowAutoPassPrompt()
    end
end

---Get sorted list of current raid members
---@return player[]
function ObisLootAddon:GetRaidMembers()
    local memberList = {}
    for i = 1, 40 do
        local name, _, _, _, _, class = GetRaidRosterInfo(i)
        if name then
            local player = self:GetPlayer(UnitGUID("raid" .. i),
                { name = Ambiguate(name, "short"), class = class })
            if player then table.insert(memberList, player) end
        end
    end
    table.sort(memberList, Core.SortRoster)
    return memberList
end

---Add player to the current raid ID roster
---@param player player
function ObisLootAddon:AddToCurrentId(player)
    if not self.currentId.roster[player.guid] then
        self.currentId.roster[player.guid] = player
    end
end

---Get all players of the current ID as dropdown data, sorted by name.
---@return {[string]: string} list guid -> colored name
---@return string[] order guids
function ObisLootAddon:GetMemberListOfCurrentId()
    local players = {}
    for guid, player in pairs(self.currentId.roster) do
        table.insert(players, self:GetPlayer(guid, player))
    end
    table.sort(players, Core.SortRoster)
    local list, order = {}, {}
    for i, player in ipairs(players) do
        list[player.guid] = player:GetColoredName()
        order[i] = player.guid
    end
    return list, order
end

---Post all rolls for an item in raid chat, in as few messages as possible.
---@param item string
function ObisLootAddon:PrintListInChat(item)
    local itemData = self.currentId.items[item]
    if not itemData or #itemData.rolls == 0 then return end
    self:SendRaidText("Würfe für " .. item, Core.PackRolls(itemData.rolls, CHAT_LIMIT), ": ")
end

---Delete all loot of the current week
local function ResetWeek()
    ClearLootState()
    table.wipe(ObisLootCharDB.Ids)
    ObisLootAddon.currentId = {
        id = 0,
        raidId = ObisLootAddon.currentId.raidId,
        items = {},
        rerollArchive = {},
        roster = {},
        dropOrder = {},
    }
    -- Also replaces this week in History, otherwise it would be restored from there
    ObisLootAddon:SaveId()
    ObisLootAddon:GROUP_ROSTER_UPDATE()
    ObisLootAddon:UpdateBossPanel()
end

local function ShowResetPrompt()
    StaticPopupDialogs["OBISLOOT_RESET_PROMPT"] = {
        text = "ObisLootAddon: Den gesamten Loot dieser Woche löschen?\nDas kann nicht rückgängig gemacht werden.",
        button1 = "Löschen",
        button2 = "Abbrechen",
        OnAccept = ResetWeek,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        showAlert = true,
        preferredIndex = 3,
    }
    StaticPopup_Show("OBISLOOT_RESET_PROMPT")
end

-- Slash commands (/ola), in the order of the help text
local COMMANDS = {
    { name = "loot", text = "Loot-Fenster öffnen oder schließen" },
    { name = "roll", text = "Laufenden Roll anzeigen" },
    { name = "config", text = "Einstellungen" },
    { name = "autopass", text = "Auto-Pass an oder aus" },
    { name = "help", text = "Diese Hilfe" },
    { name = "dump", text = "Gespeicherte Daten ausgeben (Fehlersuche)" },
    { name = "post", usage = "post [Item] [Anzahl]", text = "Roll für ein Item starten", manager = true },
    { name = "stop", text = "Roll beenden", manager = true },
    { name = "reroll", text = "Reroll starten", manager = true },
    { name = "lootmaster", text = "Loot Master Modus an oder aus", manager = true },
    { name = "token", text = "Set-Tokens getrennt zählen an oder aus", manager = true },
    { name = "record", usage = "record start/stop/winner", text = "Würfe aus dem Chat aufzeichnen", manager = true },
    { name = "reset", text = "Loot dieser Woche löschen", manager = true },
    { name = "debug", usage = "debug loot/draw", text = "Loot simulieren", manager = true },
}

local function PrintHelp(isManager)
    ObisLootAddon:Print("Befehle:")
    for _, command in ipairs(COMMANDS) do
        if isManager or not command.manager then
            ObisLootAddon:Print("  /ola " .. (command.usage or command.name) .. " - " .. command.text)
        end
    end
end

local function Commands(msg)
    local cmd, item, count = ObisLootAddon:GetArgs(msg, 3)

    local isManager = ObisLootAddon:IsManager()
    local command
    for _, known in ipairs(COMMANDS) do
        if known.name == cmd then command = known end
    end
    if not command or cmd == "help" then return PrintHelp(isManager) end
    if command.manager and not isManager then
        ObisLootAddon:Print("Nur Raidleiter, Assists und der Loot Master können diesen Befehl nutzen.")
        return
    end

    if cmd == "post" and item then
        if not ObisLootAddon:CanStartRoll() then return end
        count = tonumber(count) or 1
        ObisLootAddon.lastBossName = nil  -- manual posts have no boss
        -- Add to loot pool if not already there (e.g. manual /ola post outside boss loot)
        if not ObisLootAddon.lootPool[item] then
            local isToken, setName = ObisLootAddon:IsSetItem(item)
            ObisLootAddon.lootPool[item] = {
                rollIDs = {},
                count = count,
                preSelections = {},
                isToken = isToken,
                setName = setName,
                tokenInfo = {},
            }
        end
        ObisLootAddon:InspectRaid()
        ObisLootAddon:StartLootRoll(item)

    elseif cmd == "stop" then
        ObisLootAddon:StopCurrentRoll()

    elseif cmd == "reroll" then
        ObisLootAddon:StartReroll()

    elseif cmd == "reset" then
        ShowResetPrompt()

    elseif cmd == "dump" then
        DevTools_Dump(ObisLootAddon.currentId)

    elseif cmd == "roll" then
        if ObisLootAddon.currentItem or ObisLootAddon.remoteRoll then
            ObisLootAddon:ShowBossPanel()
        else
            ObisLootAddon:Print("Kein aktives Item zum Anzeigen")
        end

    elseif cmd == "record" then
        local subcmd = item
        if subcmd == "start" then
            IsRecording = true
            ObisLootAddon.currentItem = nil
            ObisLootAddon:RegisterEvent("CHAT_MSG_SYSTEM")
            ObisLootAddon:Print("Aufzeichnung gestartet")
        elseif subcmd == "stop" then
            if ObisLootAddon.currentItem then
                ObisLootAddon:ErgebnisseAusgeben()
                ObisLootAddon:SaveId()
            end
            IsRecording = false
            ObisLootAddon.currentItem = nil
            ObisLootAddon:UnregisterEvent("CHAT_MSG_SYSTEM")
            ObisLootAddon:Print("Aufzeichnung beendet")
        elseif subcmd == "winner" and ObisLootAddon.currentItem then
            ObisLootAddon:ErgebnisseAusgeben()
            ObisLootAddon:SaveId()
        end

    elseif cmd == "lootmaster" then
        ObisLootAddon:SetLootMaster(not ObisLootCharDB.isLootMaster)

    elseif cmd == "token" then
        ObisLootAddon:SetTokenHandling(not ObisLootCharDB.tokenHandling)

    elseif cmd == "autopass" then
        ObisLootAddon:SetAutoPass(not ObisLootCharDB.autoPass)

    elseif cmd == "config" then
        ObisLootAddon:ToggleSettings()

    elseif cmd == "loot" then
        ObisLootAddon:ToggleLootPopup()

    elseif cmd == "debug" then
        local subcmd = item
        if subcmd == "loot" then
            ObisLootAddon:DebugSimulateLoot()
        elseif subcmd == "draw" then
            ObisLootAddon:DebugSimulateDraw()
        else
            ObisLootAddon:Print("Debug Befehle:")
            ObisLootAddon:Print("  /ola debug loot  - Simuliert einen Loot-Drop")
            ObisLootAddon:Print("  /ola debug draw  - Simuliert ein Unentschieden")
        end
    end
end

ObisLootAddon:RegisterChatCommand("ola", Commands)
