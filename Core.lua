--- Core.lua - Pure logic functions for ObisLootAddon
--- No WoW API dependencies. Testable standalone with busted or plain Lua.

local Core = {}

---@type {[integer|string]: string|integer}
Core.ROLL_TIERS = {
    [100] = "mainspec",
    [50]  = "offspec",
    [10]  = "transmog",
    mainspec = 100,
    offspec  = 50,
    transmog = 10,
}

---Parse a roll system message into structured data
---@param text string? The system message text
---@param pattern string The locale-specific pattern to match
---@return {name: string, rollValue: integer, rollArt: string}?
function Core.ParseRollText(text, pattern)
    if not text then return nil end
    local name, roll, max = string.match(text, pattern)
    if not name then return nil end
    local rollArt = Core.ROLL_TIERS[tonumber(max)]
    if not rollArt then return nil end
    return {
        name     = name,
        rollValue = tonumber(roll),
        rollArt  = rollArt,
    }
end

---The game only allows trading an item to players who were there when it dropped.
---@param playerGuid string
---@param itemData item?
---@return boolean true too if nobody recorded the drop, e.g. for manual posts
function Core.WasPresent(playerGuid, itemData)
    local present = itemData and itemData.present
    return not present or present[playerGuid] == true
end

---Roll with a range that does not belong to any tier, e.g. /roll 20.
---@param text string
---@param pattern string
---@return string? name, integer? max
function Core.ParseInvalidRoll(text, pattern)
    local name, _, max = string.match(text or "", pattern)
    max = tonumber(max)
    if not name or Core.ROLL_TIERS[max] then return nil end
    return name, max
end

---Item to roll after the current one: the rest of the same boss in drop order,
---then the newest boss with open items.
---@param dropOrder string[]
---@param bossOf fun(itemLink: string): string?
---@param isPending fun(itemLink: string): boolean
---@param currentItem string
---@return string? itemLink
function Core.FindNextItem(dropOrder, bossOf, isPending, currentItem)
    local function firstOf(boss)
        for _, link in ipairs(dropOrder) do
            if link ~= currentItem and isPending(link) and bossOf(link) == boss then return link end
        end
    end
    local sameBoss = firstOf(bossOf(currentItem))
    if sameBoss then return sameBoss end
    for i = #dropOrder, 1, -1 do
        local link = dropOrder[i]
        if link ~= currentItem and isPending(link) then return firstOf(bossOf(link)) end
    end
end

---Sort for rollArt (descending tier), then main > alt, then roll value (descending)
---@param left roll
---@param right roll
---@return boolean
function Core.SortRolls(left, right)
    if left.rollArt ~= right.rollArt then
        return Core.ROLL_TIERS[left.rollArt] > Core.ROLL_TIERS[right.rollArt]
    end
    if left.player.isMain ~= right.player.isMain then
        return left.player.isMain
    end
    return left.roll > right.roll
end

---Sort roster alphabetically by name (case-insensitive)
---@param left player
---@param right player
---@return boolean
function Core.SortRoster(left, right)
    return string.lower(left.name or "") < string.lower(right.name or "")
end

---Count how many items a player has won in a given tier.
---When tokenHandling is true, only counts wins from the same category
---(token items or non-token items) to keep winning pools separate.
---@param playerGuid string
---@param rollArt string
---@param items itemDict
---@param isToken boolean? Filter: true=only tokens, false=only non-tokens, nil=all
---@return integer
function Core.GetCountWins(playerGuid, rollArt, items, isToken)
    local count = 0
    for _, item in pairs(items) do
        if isToken == nil or (item.isToken == true) == isToken then
            for _, gewinner in pairs(item.gewinner) do
                if gewinner.player.guid == playerGuid and gewinner.rollArt == rollArt then
                    count = count + 1
                end
            end
        end
    end
    return count
end

---Rank rolls and decide who wins.
---Priority: roll tier, main before alt, fewest prior wins, roll value.
---Players who are exactly equal at the cutoff are returned as `tied`: they have
---to reroll for the remaining `count - #winners` items.
---@param rolls roll[]
---@param count integer Number of items to award
---@param winsOf fun(roll: roll): integer? prior wins that count for this roll
---@return roll[] winners Certain winners, best first
---@return roll[] tied Players tied for the remaining items (empty if no draw)
---@return roll[] ranking All rolls, best first
function Core.DecideRolls(rolls, count, winsOf)
    local ranked = {}
    for i, roll in ipairs(rolls) do
        ranked[i] = {
            roll = roll,
            tier = Core.ROLL_TIERS[roll.rollArt],
            main = roll.player.isMain and 1 or 0,
            wins = winsOf(roll) or 0,
        }
    end

    ---Negative if a ranks before b, 0 if they are exactly equal
    local function compare(a, b)
        if a.tier ~= b.tier then return b.tier - a.tier end
        if a.main ~= b.main then return b.main - a.main end
        if a.wins ~= b.wins then return a.wins - b.wins end
        return b.roll.roll - a.roll.roll
    end
    table.sort(ranked, function(a, b) return compare(a, b) < 0 end)

    local winners, tied, ranking = {}, {}, {}
    local cutoff, following = ranked[count], ranked[count + 1]
    local isDraw = cutoff and following and compare(cutoff, following) == 0
    for i, entry in ipairs(ranked) do
        ranking[i] = entry.roll
        if isDraw and compare(entry, cutoff) == 0 then
            table.insert(tied, entry.roll)
        elseif i <= count then
            table.insert(winners, entry.roll)
        end
    end
    return winners, tied, ranking
end

---Determine the winners of a roll, see DecideRolls.
---When isToken is set, only counts wins from the same category (separate pools).
---@param rolls roll[]
---@param count integer Number of items to award
---@param items itemDict All items (for win-count lookup)
---@param isToken boolean? Token filter for win counting (nil=count all)
---@return roll[] winners Certain winners, best first
---@return roll[] tied Players tied for the remaining items (empty if no draw)
function Core.ErmittleGewinner(rolls, count, items, isToken)
    local winners, tied = Core.DecideRolls(rolls, count, function(roll)
        return Core.GetCountWins(roll.player.guid, roll.rollArt, items, isToken)
    end)
    return winners, tied
end

---Give a won item to another player. They get their own roll for this item, or
---none if they did not roll: the roll of the previous winner is not theirs.
---@param winner roll entry in item.gewinner, changed in place
---@param player player
---@param rolls roll[]?
function Core.ReassignWinner(winner, player, rolls)
    winner.player, winner.traded = player, nil
    winner.roll, winner.wins = 0, nil
    for _, roll in ipairs(rolls or {}) do
        if roll.player.guid == player.guid then
            winner.roll, winner.rollArt, winner.wins = roll.roll, roll.rollArt, roll.wins
            return
        end
    end
end

---Pending items a player has not chosen anything for.
---@param lootPool lootPool
---@param items itemDict
---@param playerGuid string
---@param rolledItem string? item the player has already rolled for
---@return string[] itemLinks
function Core.FindUndecided(lootPool, items, playerGuid, rolledItem)
    local undecided = {}
    for itemLink, entry in pairs(lootPool) do
        if items[itemLink] and itemLink ~= rolledItem and not entry.preSelections[playerGuid] then
            table.insert(undecided, itemLink)
        end
    end
    table.sort(undecided)
    return undecided
end

---Check if a player has already rolled for the current item
---@param playerGuid string
---@param rolls roll[]
---@return boolean
function Core.HasAlreadyRolled(playerGuid, rolls)
    for _, roll in pairs(rolls) do
        if roll.player.guid == playerGuid then
            return true
        end
    end
    return false
end

---Check if a player is eligible for a reroll (was in previous winners)
---@param playerGuid string
---@param rerollGewinner roll[]
---@return boolean
function Core.IsRerollEligible(playerGuid, rerollGewinner)
    for _, winner in pairs(rerollGewinner) do
        if winner.player.guid == playerGuid then
            return true
        end
    end
    return false
end

---Check if a player's raid rank grants manager permissions
---@param raidRank integer? 0=member, 1=assist, 2=leader
---@return boolean
function Core.IsManager(raidRank)
    if not raidRank then return false end
    return raidRank >= 1
end

---Count pre-selections.
---@param preSelections table<string, string> guid -> selection
---@return table<string, integer> counts
function Core.CountPreSelections(preSelections)
    local counts = { mainspec = 0, offspec = 0, transmog = 0, pass = 0 }
    for _, selection in pairs(preSelections) do
        if counts[selection] then counts[selection] = counts[selection] + 1 end
    end
    return counts
end

Core.CLASS_IDS = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, DEATHKNIGHT = 6, SHAMAN = 7,
    MAGE = 8, WARLOCK = 9, MONK = 10, DRUID = 11, DEMONHUNTER = 12, EVOKER = 13,
}

---Inventory slots an item can go into
Core.EQUIP_SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CLOAK = { 15 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
    INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
    INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_RANGED = { 16 }, INVTYPE_RANGEDRIGHT = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
}

---Whether a drop could replace one of the worn items. A higher item level or a
---higher upgrade track is enough, and an equal item counts too.
---@param drop {level: integer, maxLevel: integer}
---@param worn {level: integer, maxLevel: integer}[] items in the matching slots
---@return boolean
function Core.IsPossibleUpgrade(drop, worn)
    for _, item in ipairs(worn) do
        if drop.level > item.level or drop.maxLevel > item.maxLevel
            or (drop.level == item.level and drop.maxLevel == item.maxLevel) then
            return true
        end
    end
    return #worn == 0
end

---Players who could want an item. A choice made in the addon beats the estimate.
---@param members table<string, string> guid -> class
---@param preSelections table<string, string> guid -> selection
---@param isPossible fun(guid: string, class: string): boolean, boolean? possible, gear unknown
---@return candidate[]
function Core.FindCandidates(members, preSelections, isPossible)
    local candidates = {}
    for guid, class in pairs(members) do
        local selection = preSelections[guid]
        if selection then
            if selection ~= "pass" then table.insert(candidates, { guid = guid }) end
        else
            local possible, unknown = isPossible(guid, class)
            if possible then table.insert(candidates, { guid = guid, unknown = unknown }) end
        end
    end
    table.sort(candidates, function(a, b) return a.guid < b.guid end)
    return candidates
end

---Candidates who have not rolled yet.
---@param candidates candidate[]
---@param rolls roll[]
---@return candidate[]
function Core.FindWaiting(candidates, rolls)
    local waiting = {}
    for _, candidate in ipairs(candidates) do
        if not Core.HasAlreadyRolled(candidate.guid, rolls) then table.insert(waiting, candidate) end
    end
    return waiting
end

---Pack names into as few chat messages as possible.
---@param names string[]
---@param maxLength integer bytes per message
---@return string[]
function Core.PackNames(names, maxLength)
    local messages, current = {}, nil
    for _, name in ipairs(names) do
        if current and #current + 2 + #name <= maxLength then
            current = current .. ", " .. name
        else
            if current then table.insert(messages, current) end
            current = name
        end
    end
    if current then table.insert(messages, current) end
    return messages
end

local TIER_LABELS = { mainspec = "MS", offspec = "OS", transmog = "TMog" }

---Rolls as short chat text, e.g. "MS: Anna 95, Bob 60 · OS: Cleo 44". Each further
---message starts with its tier again.
---@param rolls roll[]
---@param maxLength integer bytes per message
---@return string[]
function Core.PackRolls(rolls, maxLength)
    local sorted = {}
    for i, roll in ipairs(rolls) do sorted[i] = roll end
    table.sort(sorted, Core.SortRolls)

    local messages, current, tier = {}, nil, nil
    for _, roll in ipairs(sorted) do
        local text = roll.player.name .. " " .. roll.roll
        local withTier = TIER_LABELS[roll.rollArt] .. ": " .. text
        local addition = roll.rollArt == tier and ", " .. text or " · " .. withTier
        if current and #current + #addition <= maxLength then
            current = current .. addition
        else
            if current then table.insert(messages, current) end
            current = withTier
        end
        tier = roll.rollArt
    end
    if current then table.insert(messages, current) end
    return messages
end

---Display order of bosses: open loot first, then the newest boss first.
---@param bossOrder string[] oldest first
---@param isPending fun(bossName: string): boolean
---@return string[]
function Core.OrderBosses(bossOrder, isPending)
    local pending, rest = {}, {}
    for i = #bossOrder, 1, -1 do
        table.insert(isPending(bossOrder[i]) and pending or rest, bossOrder[i])
    end
    for _, bossName in ipairs(rest) do table.insert(pending, bossName) end
    return pending
end

---Check if a loot item meets the quality threshold
---@param quality integer? Item quality (0=Poor..5=Legendary)
---@param threshold integer Minimum quality to consider relevant
---@return boolean
function Core.IsLootRelevant(quality, threshold)
    if not quality then return false end
    return quality >= threshold
end

---Class-to-armor-type mapping
Core.ARMOR_CLASSES = {
    WARRIOR     = "Plate",
    PALADIN     = "Plate",
    DEATHKNIGHT = "Plate",
    HUNTER      = "Mail",
    SHAMAN      = "Mail",
    EVOKER      = "Mail",
    ROGUE       = "Leather",
    DRUID       = "Leather",
    MONK        = "Leather",
    DEMONHUNTER = "Leather",
    MAGE        = "Cloth",
    WARLOCK     = "Cloth",
    PRIEST      = "Cloth",
}

---Localized armor subtype patterns (EN + DE)
Core.ARMOR_PATTERNS = {
    Plate   = { "Plate", "Platte" },
    Mail    = { "Mail", "Kette" },
    Leather = { "Leather", "Leder" },
    Cloth   = { "Cloth", "Stoff" },
}

---Check if a class can equip an item based on armor subtype string.
---Returns true for non-armor items (trinkets, rings, etc.) and unknown classes.
---@param className string? English class name (e.g. "WARRIOR")
---@param itemSubType string? Localized item subtype from GetItemInfo
---@return boolean
function Core.CheckArmorEligibility(className, itemSubType)
    if not className or not itemSubType or itemSubType == "" then return true end

    local classArmor = Core.ARMOR_CLASSES[className]
    if not classArmor then return true end

    local patterns = Core.ARMOR_PATTERNS[classArmor]
    if not patterns then return true end

    -- Check if it matches this class's armor type
    for _, pattern in ipairs(patterns) do
        if itemSubType == pattern then
            return true
        end
    end

    -- Check if it's an armor type at all (if not, it's a trinket/ring — equippable by all)
    for _, armorGroup in pairs(Core.ARMOR_PATTERNS) do
        for _, pattern in ipairs(armorGroup) do
            if itemSubType == pattern then
                return false -- It IS armor, just not this class's
            end
        end
    end

    return true -- Not an armor-type item
end

---Check if gaining one more set piece would complete a set bonus (2pc or 4pc).
---@param currentPieces integer
---@return boolean
function Core.HasSetBonusPriority(currentPieces)
    return currentPieces == 1 or currentPieces == 3
end

---Build summary text for pre-selections (e.g. "3 MS, 1 OS").
---@param preSelections {[string]: string} Map of playerGuid → selection
---@return string
function Core.BuildPreRollSummary(preSelections)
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

---Compute the timestamp of the start of the current WoW weekly reset period.
---@param serverTime integer Current server time (epoch seconds)
---@param secondsUntilReset integer Seconds until the next weekly reset
---@return integer weekStart Epoch timestamp of when this reset week began
function Core.ComputeWeekStart(serverTime, secondsUntilReset)
    return serverTime + secondsUntilReset - (7 * 24 * 60 * 60)
end

---Extract the base itemID from a WoW item link string.
---@param itemLink string?
---@return string? itemID
function Core.ExtractItemID(itemLink)
    if not itemLink then return nil end
    local id = string.match(itemLink, "|Hitem:(%d+):")
    return id
end

---Count the number of bonus IDs encoded in a WoW item link.
---@param itemLink string?
---@return integer bonusCount
function Core.CountBonusIDs(itemLink)
    if not itemLink then return 0 end
    local itemString = string.match(itemLink, "|Hitem:([^|]+)|")
    if not itemString then return 0 end
    local fields = {}
    for field in string.gmatch(itemString, "([^:]*):?") do
        table.insert(fields, field)
    end
    local numBonuses = tonumber(fields[13]) or 0
    return numBonuses
end

---Assign item variants to winners: best variant (most bonus IDs) to highest-priority winner.
---Modifies gewinner entries in-place by setting variantLink.
---@param gewinner roll[]
---@param variants itemVariant[]
function Core.AssignVariantsToWinners(gewinner, variants)
    local sorted = {}
    for i, v in ipairs(variants) do sorted[i] = v end
    table.sort(sorted, function(a, b) return a.bonusCount > b.bonusCount end)
    for i, winner in ipairs(gewinner) do
        if sorted[i] then
            winner.variantLink = sorted[i].link
        end
    end
end

---Find the entry that a variant of an item belongs to: same base itemID,
---dropped by the same boss on the same difficulty.
---@param itemID string?
---@param items itemDict
---@param bossName string?
---@param difficulty integer?
---@param pending table<string, any>? Only consider keys that exist in this table
---@return string? existingKey
function Core.FindGroupKey(itemID, items, bossName, difficulty, pending)
    if not itemID or not bossName or not difficulty then return nil end
    for key, data in pairs(items) do
        if (not pending or pending[key]) and data.bossName == bossName
            and data.difficulty == difficulty and Core.ExtractItemID(key) == itemID then
            return key
        end
    end
    return nil
end

---Variants that have not been handed to a winner yet.
---@param variants itemVariant[]
---@param gewinner roll[] Winners that already got a copy
---@param itemKey string Link used for winners without an explicit variant
---@return itemVariant[]
function Core.RemainingVariants(variants, gewinner, itemKey)
    local used = {}
    for _, winner in ipairs(gewinner) do
        local link = winner.variantLink or itemKey
        used[link] = (used[link] or 0) + 1
    end
    local remaining = {}
    for _, variant in ipairs(variants) do
        if (used[variant.link] or 0) > 0 then
            used[variant.link] = used[variant.link] - 1
        else
            table.insert(remaining, variant)
        end
    end
    return remaining
end

---Raid IDs of a history table, newest first. Both the weekly format
---("W-2026-04-01") and the older one ("<raid>-14-2026-03-21") end with a date.
---@param history table<string, id>
---@return string[] raidIds
function Core.SortedRaidIds(history)
    local ids = {}
    for raidId in pairs(history) do table.insert(ids, raidId) end
    local function dateOf(raidId)
        return string.match(raidId, "%d%d%d%d%-%d%d%-%d%d$") or ""
    end
    table.sort(ids, function(a, b)
        local dateA, dateB = dateOf(a), dateOf(b)
        if dateA ~= dateB then return dateA > dateB end
        return a < b
    end)
    return ids
end

Core.HISTORY_WEEKS = 12

---Delete all but the newest recorded weeks. Weeks without a raid do not count.
---@param history table<string, id> Modified in place
---@param keep integer Number of weeks to keep
---@param currentRaidId string? Never deleted
function Core.PruneHistory(history, keep, currentRaidId)
    for i, raidId in ipairs(Core.SortedRaidIds(history)) do
        if i > keep and raidId ~= currentRaidId then history[raidId] = nil end
    end
end

-- Attach to addon in WoW environment
if ObisLootAddon then
    ObisLootAddon.Core = Core
end

return Core
