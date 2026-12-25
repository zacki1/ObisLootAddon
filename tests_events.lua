--- tests_events.lua - Event, sync and trade tests against a stubbed WoW API.
--- Run with: lua tests_events.lua

-- ===================== WoW API stubs =====================
strmatch = string.match
format = string.format
date = os.date
unpack = unpack or table.unpack
table.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

local world = {}   -- mutable state read by the stubs
local chat, sent   -- captured raid chat / sync payloads

IsInRaid = function() return world.inRaid end
UnitName = function(unit)
    if unit == "player" then return "Me" end
    if unit == "NPC" then return world.tradePartner end
    local index = tonumber((unit:match("^raid(%d+)$")))
    return index and world.raid[index] and world.raid[index].name
end
local function guidOf(name) return world.guids[name] end
UnitGUID = function(unit) return guidOf(UnitName(unit) or unit) end
GetUnitName = UnitName
Ambiguate = function(name) return (name:gsub("%-Home$", "")) end
GetRaidRosterInfo = function(i)
    local m = world.raid[i]
    if m then return m.name, m.rank or 0, 1, 80, "Magier", "MAGE" end
end
UnitIsGroupLeader = function() return true end
GetPlayerInfoByGUID = function(guid)
    for name, g in pairs(world.guids) do
        if g == guid and not world.uncached[guid] then return "Magier", "MAGE", "", "", 1, name, "" end
    end
end
GetRealmName = function() return "Home" end
RAID_CLASS_COLORS = { MAGE = {}, PRIEST = {} }
for _, c in pairs(RAID_CLASS_COLORS) do
    c.WrapTextInColorCode = function(_, text) return "|cff3fc7eb" .. text .. "|r" end
end
SendChatMessage = function(msg) table.insert(chat, msg) end
RandomRoll = function(_, max) table.insert(world.rolled, max) end
RollOnLoot = function() end
GetInstanceInfo = function() return "Raid", world.instanceType, world.difficulty, "", 0, 0, false, world.instanceId end
GetLootRollItemInfo = function() return 1, "Item", 1, 4 end
GetLootRollItemLink = function() return world.lootLink end
GetServerTime = function() return 1800000000 end
C_DateAndTime = { GetSecondsUntilWeeklyReset = function() return 1000 end }
StaticPopupDialogs = {}
StaticPopup_Show = function(name) world.popup = name end
GetTime = function() return world.time end
local timers = {}
C_Timer = { After = function(delay, f) table.insert(timers, { delay = delay, f = f }) end }
---Run the timers that are waiting now, not the ones they start
local function tick() local due = timers; timers = {}; for _, timer in ipairs(due) do timer.f() end end
UnitClass = function(unit) return "", world.classes[UnitName(unit)] or "MAGE" end
UnitLevel = function() return 80 end
UnitIsVisible = function(unit) return not world.far[UnitName(unit)] end
CanInspect = function() return true end
NotifyInspect = function(unit) table.insert(world.inspected, UnitName(unit)) end
ClearInspectPlayer = function() end
GetInventoryItemLink = function(unit, slot) return (world.gear[UnitName(unit)] or {})[slot] end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
ITEM_CLASSES_ALLOWED = "Klassen: %s"
LOCALIZED_CLASS_NAMES_MALE = { MAGE = "Magier", HUNTER = "Jäger", DEMONHUNTER = "Dämonenjäger" }
LOCALIZED_CLASS_NAMES_FEMALE = {}
C_TooltipInfo = { GetHyperlink = function(l) return { lines = { { leftText = world.tooltip[l] } } } end }
GetItemInfo = function() end
IsEquippableItem = function() return true end
---Items are named "level/maxLevel" for the inspect tests
C_Item = {
    GetDetailedItemLevelInfo = function(l) return tonumber(l:match("(%d+)/")) end,
    GetItemUpgradeInfo = function(l) return { maxItemLevel = tonumber(l:match("/(%d+)")) or 0 } end,
    GetItemInfoInstant = function(l) return 1, "", "", l:find("Kopf") and "INVTYPE_HEAD" or "" end,
    DoesItemContainSpec = function(l, classId) return l:find("Kopf") ~= nil and classId == 8 end,
}
InCombatLockdown = function() return world.combat end
CheckInteractDistance = function()
    if world.combat then error("ADDON_ACTION_BLOCKED") end
    return true
end
InitiateTrade = function() end
ERR_TRADE_COMPLETE = "Trade complete."
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and #world.bag or 0 end,
    GetContainerItemInfo = function(_, slot) return world.bag[slot] end,
    PickupContainerItem = function(_, slot) world.bag[slot].isLocked = true; world.cursor = world.bag[slot].hyperlink end,
}
ClickTradeButton = function(i) world.tradeSlots[i] = world.cursor end

-- ===================== Addon under test =====================
local slash
ObisLootAddon = { Player = {}, Interface = {}, ROLL_PATTERN = "(.+) würfelt. Ergebnis: (%d+) %(1%-(%d+)%)" }
local A = ObisLootAddon
function A:RegisterEvent() end
function A:UnregisterEvent() end
function A:RegisterComm() end
function A:Print() end
function A:RegisterChatCommand(_, handler) slash = handler end
function A:GetArgs(msg) return msg:match("^(%S+)%s*(%S*)") end
function A:Serialize(payload) return payload end
function A:Deserialize(payload) return true, payload end
function A:SendCommMessage(_, payload) table.insert(sent, payload) end
function A:SaveId() if self.currentId.raidId then ObisLootCharDB.History[self.currentId.raidId] = self.currentId end end
function A:GetInstanceInformation()
    if world.instanceType == "raid" then return "Raid", "raid", world.difficulty end
end

A.Core = dofile("Core.lua")
assert(loadfile("player.lua"))("ObisLootAddon", {})
for _, file in ipairs({ "Events.lua", "TradeAssistant.lua", "Sync.lua", "LootManager.lua", "GearInspector.lua", "TokenManager.lua", "DebugMode.lua" }) do dofile(file) end
local noop = function() end
A.UpdateBossPanel, A.UpdateLootPopup, A.UpdateRollDisplay, A.ResetPanelDismissed = noop, noop, noop, noop
A.HidePanelForFight, A.RestorePanelAfterFight, A.UpdatePreSelection = noop, noop, noop
A.RefreshCandidates, A.RefreshSettings, A.RefreshRollDisplay = noop, noop, noop
function A:IsPanelKeptClosed() return world.panelClosed end
function A:ShowNotice(text) table.insert(world.notices, text) end
function A:ToggleSettings() world.settings = true end
function A:ShowBossPanel() world.panel = true end
function A:IsSetItem() return world.isToken, world.isToken and "Set" or nil end

-- ===================== Test framework =====================
local passed, failed = 0, 0

local function reset()
    chat, sent = {}, {}
    world = {
        inRaid = true, instanceType = "raid", difficulty = 15, instanceId = 1, isToken = false,
        raid = { { name = "Me", rank = 2 }, { name = "Xara" }, { name = "Ymir" }, { name = "Zäcki" } },
        guids = {
            Me = "Player-1-0000000A", Xara = "Player-1-0000000B",
            Ymir = "Player-1-0000000C", ["Zäcki"] = "Player-1-0000000D",
        },
        uncached = {}, bag = {}, tradeSlots = {},
        notices = {}, rolled = {}, time = 1000, classes = {}, far = {}, inspected = {}, gear = {}, tooltip = {},
    }
    ObisLootAddonDB = { MainRoster = {} }
    ObisLootCharDB = { isLootMaster = false, tokenHandling = false, autoPass = false, Ids = {}, History = {} }
    A.currentId = { id = 0, raidId = "W", items = {}, roster = {}, dropOrder = {} }
    ObisLootCharDB.Ids[0] = A.currentId
    A.remoteRoll, A.rolledItem, A.invalidRolls = nil, nil, nil
    A.currentItem, A.lootPool, A.rerollArchive, A.lastBossName, A.pendingTrades = nil, {}, {}, "Boss", nil
end

local function test(name, fn)
    reset()
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else failed = failed + 1 end
    print((ok and "  PASS: " or "  FAIL: ") .. name .. (ok and "" or " - " .. tostring(err)))
end

local function eq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "eq") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function link(id, bonus)
    return "|cffa335ee|Hitem:" .. id .. "::::::::80:1::3:1:" .. (bonus or 1) .. ":::|h[Item" .. id .. "]|h|r"
end
local function drop(itemLink) world.lootLink = itemLink; A:START_LOOT_ROLL(nil, 1) end
local function roll(name, value) A:CHAT_MSG_SYSTEM(nil, name .. " würfelt. Ergebnis: " .. value .. " (1-100)") end
local function winner(name, value)
    return { player = { name = name, guid = world.guids[name], class = "MAGE", isMain = true }, roll = value or 1, rollArt = "mainspec" }
end

-- ===================== Draws and rerolls =====================
print("\n=== Draws and rerolls ===")

test("only tied players can reroll and the reroll decides the item", function()
    local item = link(1)
    drop(item)
    A:StartLootRoll(item)
    roll("Xara", 90); roll("Ymir", 90); roll("Zäcki", 10)
    A:StopCurrentRoll()
    eq(A.currentItem, item, "item stays active")
    eq(#A.currentId.items[item].gewinner, 0, "no winner yet")
    slash("reroll")
    roll("Zäcki", 100); roll("Xara", 20); roll("Ymir", 50)
    eq(#A.currentId.items[item].rolls, 2, "accepted rerolls")
    A:StopCurrentRoll()
    eq(#A.currentId.items[item].gewinner, 1)
    eq(A.currentId.items[item].gewinner[1].player.name, "Ymir")
    eq(A.currentItem, nil)
end)

test("certain winner of a drawn multi-drop is kept", function()
    local item = link(1)
    drop(item); drop(item)
    A:StartLootRoll(item)
    roll("Me", 99); roll("Xara", 50); roll("Ymir", 50)
    A:StopCurrentRoll()
    A:StartReroll()
    roll("Xara", 5); roll("Ymir", 4)
    A:StopCurrentRoll()
    local g = A.currentId.items[item].gewinner
    eq(#g, 2); eq(g[1].player.name, "Me"); eq(g[2].player.name, "Xara")
end)

test("a new roll after an open draw is not restricted", function()
    drop(link(1)); drop(link(2))
    A:StartLootRoll(link(1))
    roll("Xara", 90); roll("Ymir", 90)
    A:StopCurrentRoll()
    A:StartLootRoll(link(2))
    roll("Zäcki", 10)
    eq(#A.currentId.items[link(2)].rolls, 1)
end)

-- ===================== Repeat drops =====================
print("\n=== Repeat drops ===")

test("heroic drop of an item already won on normal gets its own entry", function()
    drop(link(1, 11))
    A.currentId.items[link(1, 11)].gewinner = { winner("Xara") }
    A.lootPool = {}
    world.difficulty = 16
    drop(link(1, 22))
    eq(A.currentId.items[link(1, 11)].count, 1, "normal count")
    eq(A.currentId.items[link(1, 22)].count, 1, "heroic count")
    eq(A.lootPool[link(1, 22)] ~= nil, true, "heroic pending")
end)

test("variants of the same kill share one entry in items and pool", function()
    drop(link(1, 11)); drop(link(1, 12)); drop(link(1, 12))
    eq(A.currentId.items[link(1, 11)].count, 3)
    eq(A.lootPool[link(1, 11)].count, 3)
    eq(A.currentId.items[link(1, 12)], nil)
end)

test("same link dropping again reopens the item and keeps the first winner", function()
    local item = link(1)
    drop(item)
    A:StartLootRoll(item); roll("Xara", 90); A:StopCurrentRoll()
    A.lastBossName = "Boss 2"
    drop(item)
    eq(A.currentId.items[item].count, 2)
    A:StartLootRoll(item); roll("Xara", 90); roll("Ymir", 5); A:StopCurrentRoll()
    local g = A.currentId.items[item].gewinner
    eq(#g, 2); eq(g[1].player.name, "Xara"); eq(g[2].player.name, "Ymir", "fewer wins")
    eq(#A.currentId.dropOrder, 1)
end)

test("returning to a drawn multi-drop rolls only for the open copy", function()
    local item = link(1)
    drop(item); drop(item); drop(link(2))
    A:StartLootRoll(item); roll("Me", 99); roll("Xara", 50); roll("Ymir", 50); A:StopCurrentRoll()
    A:StartLootRoll(link(2)); roll("Me", 1); A:StopCurrentRoll()
    A:StartLootRoll(item)
    eq(A.currentId.items[item].count, 2)
    roll("Me", 100); roll("Xara", 3); A:StopCurrentRoll()
    eq(A.currentId.items[item].gewinner[2].player.name, "Xara")
end)

test("token wins are counted separately for boss drops", function()
    ObisLootCharDB.tokenHandling = true
    drop(link(1))
    A:StartLootRoll(link(1)); roll("Xara", 90); A:StopCurrentRoll()
    world.isToken = true
    drop(link(2))
    eq(A.currentId.items[link(2)].isToken, true)
    A:StartLootRoll(link(2)); roll("Xara", 90); roll("Ymir", 5); A:StopCurrentRoll()
    eq(A.currentId.items[link(2)].gewinner[1].player.name, "Xara")
end)

-- ===================== Sync =====================
print("\n=== Sync ===")

test("heroic winners do not overwrite the normal item", function()
    drop(link(1, 11))
    A.currentId.items[link(1, 11)].gewinner = { winner("Xara") }
    A:HandleWinnersSync({ raidId = "W", itemLink = link(1, 22), count = 1, bossName = "Boss", difficulty = 16,
        gewinner = { winner("Ymir") } })
    eq(A.currentId.items[link(1, 11)].gewinner[1].player.name, "Xara")
    eq(A.currentId.items[link(1, 22)].gewinner[1].player.name, "Ymir")
end)

test("winners for a variant of the same kill update the local entry", function()
    drop(link(1, 11))
    A:HandleWinnersSync({ raidId = "W", itemLink = link(1, 12), count = 1, bossName = "Boss", difficulty = 15,
        gewinner = { winner("Ymir") } })
    eq(A.currentId.items[link(1, 11)].gewinner[1].player.name, "Ymir")
    eq(A.currentId.items[link(1, 12)], nil)
end)

-- ===================== Trades =====================
print("\n=== Trades ===")

local function wonBy(itemLink, ...)
    A.currentId.items[itemLink] = { count = select("#", ...), rolls = {}, gewinner = { ... } }
end

test("items are not placed into a trade with someone else", function()
    wonBy(link(1), winner("Xara"))
    world.bag = { { hyperlink = link(1) } }
    A:StartTrade("Xara", link(1))
    world.tradePartner = "Ymir"
    A:TRADE_SHOW()
    A:UI_INFO_MESSAGE(nil, 0, ERR_TRADE_COMPLETE)
    eq(#world.tradeSlots, 0)
    eq(A:IsTraded(link(1), world.guids.Xara), false)
end)

test("only items found in the bags are marked as traded", function()
    wonBy(link(1), winner("Xara")); wonBy(link(2), winner("Xara"))
    world.bag = { { hyperlink = link(2) } }
    A:StartTrade("Xara", link(1))
    world.tradePartner = "Xara"
    A:TRADE_SHOW()
    A:UI_INFO_MESSAGE(nil, 0, ERR_TRADE_COMPLETE)
    eq(world.tradeSlots[1], link(2))
    eq(A:IsTraded(link(1), world.guids.Xara), false)
    eq(A:IsTraded(link(2), world.guids.Xara), true)
end)

test("two copies for one player are tracked separately", function()
    local first, second = winner("Xara"), winner("Xara")
    wonBy(link(1), first, second)
    world.bag = { { hyperlink = link(1) } }
    A:StartTrade("Xara", link(1))
    world.tradePartner = "Xara"
    A:TRADE_SHOW()
    A:UI_INFO_MESSAGE(nil, 0, ERR_TRADE_COMPLETE)
    eq(A:IsTraded(link(1), world.guids.Xara, first), true)
    eq(A:IsTraded(link(1), world.guids.Xara, second), false)
end)

test("range check does not call protected API in combat", function()
    world.combat = true
    eq(A:IsInTradeRange("Xara"), false)
    A:StartTrade("Xara", link(1))
    eq(A.pendingTrades, nil)
end)

-- ===================== Player lookup =====================
print("\n=== Player lookup ===")

test("uncached winner uses the synced name", function()
    world.uncached[world.guids.Xara] = true
    local w = winner("Xara")
    local p = A:GetPlayer(w.player.guid, w.player)
    eq(p.name, "Xara"); eq(p.class, "MAGE")
end)

test("uncached player without any data is displayable but never saved", function()
    local p = A:GetPlayer("Player-9-000000FF")
    eq(p:GetColoredName(), "|cff3fc7ebUnbekannt|r")
    A:AddToMainRoster(p)
    eq(next(ObisLootAddonDB.MainRoster), nil)
end)

test("rolls from strangers are ignored instead of raising an error", function()
    drop(link(1)); A:StartLootRoll(link(1))
    roll("Fremder", 100)
    eq(#A.currentId.items[link(1)].rolls, 0)
end)

test("rolls use the saved main/alt flag", function()
    local p = A:GetPlayer(world.guids.Xara)
    p.isMain = false
    A:AddToMainRoster(p)
    eq(A:GetPlayer("Xara").isMain, false)
end)

test("colored names with umlauts resolve", function()
    eq(A:GetPlayer("|cff3fc7ebZäcki|r").guid, world.guids["Zäcki"])
end)

test("roster update stores raid members", function()
    A:GROUP_ROSTER_UPDATE()
    eq(A.currentId.roster[world.guids["Zäcki"]].name, "Zäcki")
end)

test("member list is keyed by guid and sorted by name", function()
    A:GROUP_ROSTER_UPDATE()
    local list, order = A:GetMemberListOfCurrentId()
    eq(#order, 4)
    eq(order[1], world.guids.Me); eq(order[4], world.guids["Zäcki"])
    eq(list[order[4]], "|cff3fc7ebZäcki|r")
end)

-- ===================== Loot pool lifetime =====================
print("\n=== Loot pool lifetime ===")

test("winners sync removes the item from the pool", function()
    drop(link(1))
    A:HandleWinnersSync({ raidId = "W", itemLink = link(1), count = 1, gewinner = { winner("Xara") }, closed = true })
    eq(next(A.lootPool), nil)
end)

test("editing an earlier winner does not remove a pending copy", function()
    drop(link(1))
    A:HandleWinnersSync({ raidId = "W", itemLink = link(1), count = 2, gewinner = { winner("Xara") } })
    eq(A.lootPool[link(1)] ~= nil, true)
end)

test("a roll without participants closes the item for viewers", function()
    drop(link(1)); A:StartLootRoll(link(1)); A:StopCurrentRoll()
    eq(sent[#sent].type, "WINNERS"); eq(sent[#sent].closed, true)
end)

test("pool survives re-entering the same raid but not a different one", function()
    A:ZONE_CHANGED_NEW_AREA()
    drop(link(1))
    world.instanceType, world.instanceId = "none", 0
    A:ZONE_CHANGED_NEW_AREA()
    world.instanceType, world.instanceId = "raid", 1
    A:ZONE_CHANGED_NEW_AREA()
    eq(next(A.lootPool) ~= nil, true, "same raid")
    world.instanceId = 2
    A:ZONE_CHANGED_NEW_AREA()
    eq(next(A.lootPool), nil, "different raid")
end)

test("leaving the raid group clears the pool", function()
    drop(link(1))
    world.inRaid = false
    A:GROUP_ROSTER_UPDATE()
    eq(next(A.lootPool), nil)
end)

test("sync messages carry only the needed player data", function()
    drop(link(1)); A:StartLootRoll(link(1)); roll("Xara", 90); A:StopCurrentRoll()
    A:BroadcastFullSync()
    local player = sent[#sent].items[link(1)].rolls[1].player
    eq(player.name, "Xara"); eq(player.guid, world.guids.Xara); eq(player.class, "MAGE")
    eq(player.realm, nil); eq(rawget(player, "coloredName"), nil)
end)

-- ===================== Sender checks =====================
print("\n=== Sender checks ===")

test("winners from a normal raid member are ignored", function()
    local payload = { type = "WINNERS", raidId = "W", itemLink = link(1), count = 1, gewinner = { winner("Xara") } }
    A:OnCommReceived("ObiLoot", payload, "RAID", "Xara")
    eq(next(A.currentId.items), nil)
    world.raid[2].rank = 1
    A:OnCommReceived("ObiLoot", payload, "RAID", "Xara-Home")
    eq(A.currentId.items[link(1)] ~= nil, true)
end)

test("loot master keeps permission after losing assist", function()
    world.raid[2].rank = 1
    A:OnCommReceived("ObiLoot", { type = "LOOT_MASTER", raidId = "W", active = true, playerName = "Xara" }, "RAID", "Xara")
    world.raid[2].rank = 0
    A:OnCommReceived("ObiLoot", { type = "WINNERS", raidId = "W", itemLink = link(1), count = 1,
        gewinner = { winner("Ymir") } }, "RAID", "Xara")
    eq(A.currentId.items[link(1)] ~= nil, true)
end)

test("normal members can still send their own pre-roll", function()
    drop(link(1))
    A:OnCommReceived("ObiLoot", { type = "PRE_ROLL", raidId = "W", itemLink = link(1),
        playerGuid = world.guids.Xara, selection = "mainspec" }, "RAID", "Xara")
    eq(A.lootPool[link(1)].preSelections[world.guids.Xara], "mainspec")
end)

-- ===================== Candidates =====================
print("\n=== Candidates ===")

---Answer inspects until nobody is left
local function inspectAll()
    for _ = 1, 20 do
        tick()
        local name = table.remove(world.inspected)
        if name then A:INSPECT_READY(nil, world.guids[name]) end
    end
end
local function names(candidates)
    local list = {}
    for i, c in ipairs(candidates) do list[i] = UnitName("player") and A:GetPlayer(c.guid).name .. (c.unknown and "?" or "") end
    return table.concat(list, ",")
end

test("a running roll cannot be replaced by another one", function()
    drop(link(1)); drop(link(2))
    A:StartLootRoll(link(1)); roll("Xara", 90)
    A:StartLootRoll(link(2))
    eq(A.currentItem, link(1))
    A:StopCurrentRoll()
    eq(#A.currentId.items[link(1)].gewinner, 1)
    A:StartLootRoll(link(2))
    eq(A.currentItem, link(2))
end)

test("stopping without a roll does nothing", function()
    slash("stop")
    eq(#chat, 0)
end)

test("candidates need the right class and no better item", function()
    -- fresh guids: the inspector remembers players for ten minutes
    world.guids = { Me = "Player-1-0000000A", Xara = "Player-2-B", Ymir = "Player-2-C", ["Zäcki"] = "Player-2-D" }
    world.classes = { ["Zäcki"] = "ROGUE" }
    world.gear = { Me = { "Kopf 710/730" }, Xara = { "Kopf 690/730" }, Ymir = { "Kopf 710/730" } }
    ObisLootCharDB.isLootMaster = true
    drop("Kopf 700/720")
    eq(names(A:GetCandidates("Kopf 700/720")), "Xara?,Ymir?", "before the inspect")
    inspectAll()
    eq(names(A:GetCandidates("Kopf 700/720")), "Xara")

    A:StartLootRoll("Kopf 700/720")
    chat = {}
    A:RemindCandidates()
    eq(#chat, 1); eq(chat[1], "Mögliches Upgrade Kopf 700/720: Xara")
    A:RemindCandidates()
    eq(#chat, 1, "not twice in a row")
    world.time = world.time + 20
    roll("Xara", 5)
    A:RemindCandidates()
    eq(#chat, 1, "everybody rolled")
end)

test("players out of range or without an answer do not block the others", function()
    world.guids = { Me = "Player-1-0000000A", Xara = "Player-3-B", Ymir = "Player-3-C", ["Zäcki"] = "Player-3-D" }
    world.far = { Xara = true }
    ObisLootCharDB.isLootMaster = true
    drop("Kopf 700/720")
    tick()
    local first = table.remove(world.inspected)
    tick()  -- timeout
    local second = table.remove(world.inspected)
    eq(first ~= nil and second ~= nil and first ~= second, true, tostring(first) .. "/" .. tostring(second))
    world.far = {}
    inspectAll()
    eq(names(A:GetCandidates("Kopf 700/720")), "Me,Xara,Ymir,Zäcki", "empty slots, all inspected")
end)

test("classes of tokens come from the tooltip", function()
    world.tooltip["Token"] = "|cffffffffKlassen: Dämonenjäger, Magier|r"
    eq(A:CanClassUseItem("MAGE", "Token"), true)
    eq(A:CanClassUseItem("DEMONHUNTER", "Token"), true)
    eq(A:CanClassUseItem("HUNTER", "Token"), false)
end)

-- ===================== Reset and prompts =====================
print("\n=== Reset and prompts ===")

test("reset is not undone by the next roster update", function()
    A.currentId.raidId = nil
    A:GROUP_ROSTER_UPDATE()
    drop(link(1))
    slash("reset")
    eq(next(A.currentId.items) ~= nil, true, "asks first")
    StaticPopupDialogs[world.popup].OnAccept()
    A:GROUP_ROSTER_UPDATE()
    eq(next(A.currentId.items), nil)
    eq(A.currentId.roster[world.guids.Xara] ~= nil, true, "roster refilled")
end)

test("loot prompts appear only inside a raid instance", function()
    world.instanceType = "none"
    A:ZONE_CHANGED_NEW_AREA()
    eq(world.popup, nil)
end)

-- ===================== Roll flow =====================
print("\n=== Roll flow ===")

---A roll message from Xara, who is assist
local function remote(kind, itemLink, guids)
    world.raid[2].rank = 1
    A:OnCommReceived("ObiLoot", { type = kind, raidId = "W", itemLink = itemLink, guids = guids }, "RAID", "Xara")
end

test("a saved choice rolls when the roll starts", function()
    drop(link(1))
    A:SetPreSelection(link(1), "offspec")
    eq(#world.rolled, 0, "waits for the roll")
    remote("ROLL_START", link(1))
    eq(table.concat(world.rolled, ","), "50")
end)

test("a choice during the roll rolls at once and only once", function()
    drop(link(1)); drop(link(2))
    remote("ROLL_START", link(1))
    eq(#world.rolled, 0)
    A:SetPreSelection(link(1), "pass"); A:SetPreSelection(link(2), "mainspec")
    eq(#world.rolled, 0, "pass and other items do not roll")
    A:SetPreSelection(link(1), "transmog"); A:SetPreSelection(link(1), "mainspec")
    eq(table.concat(world.rolled, ","), "10")
    eq(A.lootPool[link(1)].preSelections[world.guids.Me], "transmog")
end)

test("the loot master's own choice rolls at once too", function()
    drop(link(1)); A:StartLootRoll(link(1))
    A:SetPreSelection(link(1), "mainspec")
    eq(table.concat(world.rolled, ","), "100")
end)

test("the end of a remote roll allows choosing again", function()
    drop(link(1)); remote("ROLL_START", link(1)); A:SetPreSelection(link(1), "mainspec")
    A:HandleWinnersSync({ raidId = "W", itemLink = link(1), count = 1, gewinner = { winner("Xara") }, closed = true })
    eq(A.remoteRoll, nil); eq(A.rolledItem, nil)
end)

test("only tied players reroll automatically", function()
    drop(link(1)); A:SetPreSelection(link(1), "mainspec")
    remote("ROLL_START", link(1))
    remote("REROLL_START", link(1), { world.guids.Xara })
    eq(#world.rolled, 1, "not tied")
    remote("REROLL_START", link(1), { world.guids.Xara, world.guids.Me })
    eq(#world.rolled, 2, "tied")
end)

test("a reroll without a draw is open for everybody", function()
    drop(link(1)); A:StartLootRoll(link(1)); roll("Xara", 90)
    A:StartReroll()
    eq(sent[#sent].type, "ROLL_START"); eq(sent[#sent].guids, nil)
end)

test("the announcement explains the rolls", function()
    drop(link(1)); A:StartLootRoll(link(1))
    eq(chat[1], "Gewürfelt wird für: " .. link(1) .. " - MS: /roll 100, OS: /roll 50, TMog: /roll 10")
end)

test("ending a roll starts the next item, but not after a draw", function()
    drop(link(1)); drop(link(2))
    A:StartLootRoll(link(1)); roll("Xara", 90); roll("Ymir", 90)
    A:StopAndStartNext()
    eq(A.currentItem, link(1), "draw first")
    A:StartReroll(); roll("Xara", 9); roll("Ymir", 8)
    A:StopAndStartNext()
    eq(A.currentItem, link(2)); eq(A:IsRolling(), true)
    eq(A:GetNextItem(), nil)
    A:StopAndStartNext()
    eq(A.currentItem, nil)
end)

test("the countdown ends only its own roll", function()
    tick()
    drop(link(1)); drop(link(2))
    A:StartLootRoll(link(1)); tick(); A:StartCountdown()
    eq(A:IsCountdownRunning(), true)
    A:StopCurrentRoll(); A:StartLootRoll(link(2))
    tick()
    eq(A.currentItem, link(2), "old countdown is ignored")
    A:StartCountdown(); A:CancelCountdown(); tick()
    eq(A.currentItem, link(2), "cancelled")
    A:StartCountdown(); tick()
    eq(A.currentItem, nil, "time is up")
end)

test("the result keeps the earlier wins", function()
    A.currentId.items[link(9)] = { count = 1, rolls = {}, gewinner = { winner("Xara") } }
    drop(link(1)); A:StartLootRoll(link(1)); roll("Xara", 90); roll("Ymir", 5)
    A:StopCurrentRoll()
    local item = A.currentId.items[link(1)]
    eq(item.gewinner[1].player.name, "Ymir")
    for _, r in ipairs(item.rolls) do eq(r.wins, r.player.name == "Xara" and 1 or 0) end
    for _, r in ipairs(sent[#sent].rolls) do eq(r.wins, r.player.name == "Xara" and 1 or 0, "synced") end
end)

test("wrong ranges are noted until the player rolls correctly", function()
    drop(link(1)); A:StartLootRoll(link(1))
    A:CHAT_MSG_SYSTEM(nil, "Xara würfelt. Ergebnis: 7 (1-20)")
    eq(A.invalidRolls[world.guids.Xara], 20)
    eq(#A.currentId.items[link(1)].rolls, 0)
    roll("Xara", 50)
    eq(A.invalidRolls[world.guids.Xara], nil)
end)

test("players who joined after the drop neither count nor win", function()
    local zaecki = table.remove(world.raid, 4)
    drop(link(1))
    table.insert(world.raid, zaecki)
    local late = world.guids["Zäcki"]
    A.lootPool[link(1)].preSelections[late] = "mainspec"
    A.lootPool[link(1)].preSelections[world.guids.Xara] = "mainspec"
    local function count(guid) local n = 0; for _, c in ipairs(A:GetCandidates(link(1))) do if c.guid == guid then n = n + 1 end end return n end
    eq(count(late), 0); eq(count(world.guids.Xara), 1)
    A:HandleFullSync({ raidId = "W", items = { [link(1)] = { count = 1, gewinner = {}, rolls = {} } } })
    A:StartLootRoll(link(1)); roll("Zäcki", 99); roll("Xara", 5)
    eq(A.invalidRolls[late], false)
    A:StopCurrentRoll()
    eq(A.currentId.items[link(1)].gewinner[1].player.name, "Xara")
    slash("post Manuell")
    roll("Zäcki", 99)
    eq(#A.currentId.items.Manuell.rolls, 1, "manual posts are open to all")
end)

test("a winner opening the trade gets the items of the loot master", function()
    A.currentId.items[link(1)] = { count = 1, rolls = {}, gewinner = { winner("Xara") } }
    world.bag = { { hyperlink = link(1) } }
    world.tradePartner = "Xara"
    A:TRADE_SHOW()
    eq(#world.tradeSlots, 0, "only for the loot master")
    ObisLootCharDB.isLootMaster = true
    world.tradePartner = "Ymir"; A:TRADE_SHOW()
    eq(#world.tradeSlots, 0, "not a winner")
    world.tradePartner = "Xara"; A:TRADE_SHOW()
    eq(world.tradeSlots[1], link(1))
    A:UI_INFO_MESSAGE(nil, 0, ERR_TRADE_COMPLETE)
    eq(A:IsTraded(link(1), world.guids.Xara), true)
end)

-- ===================== Winner changes =====================
print("\n=== Winner changes ===")

test("a new winner gets their own roll, or none", function()
    drop(link(1)); A:StartLootRoll(link(1))
    roll("Xara", 90); roll("Ymir", 40)
    A:StopCurrentRoll()
    local item = A.currentId.items[link(1)]
    local win = item.gewinner[1]
    A:MarkAsTraded(link(1), world.guids.Xara, win)
    A:ChangeWinner(link(1), win, A:GetPlayer(world.guids.Ymir))
    eq(win.player.name, "Ymir"); eq(win.roll, 40)
    eq(A:IsTraded(link(1), world.guids.Ymir, win), false)
    A:ChangeWinner(link(1), win, A:GetPlayer(world.guids["Zäcki"]))
    eq(win.roll, 0, "did not roll")
    eq(item.rolls[1].player.name, "Xara", "recorded rolls stay"); eq(item.rolls[1].roll, 90)
    A:ChangeWinner(link(1), win, A:GetPlayer(world.guids.Xara))
    eq(win.roll, 90); eq(A:IsTraded(link(1), world.guids.Xara, win), false, "not handed over again")
end)

test("a removed winner frees the item for everyone", function()
    drop(link(1)); A:StartLootRoll(link(1)); roll("Xara", 90); A:StopCurrentRoll()
    sent = {}
    A:ChangeWinner(link(1), A.currentId.items[link(1)].gewinner[1], nil)
    eq(#A.currentId.items[link(1)].gewinner, 0)
    eq(sent[1].type, "WINNERS"); eq(#sent[1].gewinner, 0)
end)

test("posting the rolls groups them by tier in few messages", function()
    local item = { count = 1, gewinner = {}, rolls = { winner("Xara", 60), winner("Ymir", 95), winner("Zäcki", 44) } }
    item.rolls[3].rollArt = "offspec"
    A.currentId.items[link(1)] = item
    A:PrintListInChat(link(1))
    eq(#chat, 1); eq(chat[1], "Würfe für " .. link(1) .. ": MS: Ymir 95, Xara 60 · OS: Zäcki 44")
    for i = 1, 40 do item.rolls[i] = winner("Xara", i) end
    chat = {}
    A:PrintListInChat(link(1))
    eq(#chat <= 4, true, #chat .. " messages")
    for _, message in ipairs(chat) do eq(#message <= 255, true, "message fits") end
    eq(chat[3]:sub(1, 4), "MS: ")
end)

-- ===================== Notices and commands =====================
print("\n=== Notices and commands ===")

test("winning is announced once and names who has the item", function()
    drop(link(1))
    local function won() return { raidId = "W", itemLink = link(1), count = 1, gewinner = { winner("Me") }, closed = true } end
    A:HandleWinnersSync(won(), "Xara-Home")
    eq(#world.notices, 1); eq(world.notices[1]:find("Xara", 1, true) ~= nil, true)
    A:HandleWinnersSync(won(), "Xara-Home")
    eq(#world.notices, 1, "repeated message")
    local traded = won(); traded.traded = { [world.guids.Me] = "x" }
    A:HandleWinnersSync(traded, "Xara-Home")
    eq(#world.notices, 1, "handed over")
end)

test("a roll is only announced if the player would miss it", function()
    local start = { raidId = "W", itemLink = link(1), bossName = "Boss", difficulty = 15 }
    drop(link(1))
    A:HandleRollStart(start); eq(#world.notices, 0, "panel is open")
    world.panelClosed = true
    A:HandleRollStart(start); eq(#world.notices, 1)
    A.lootPool[link(1)].preSelections[world.guids.Me] = "pass"
    A:HandleRollStart(start); eq(#world.notices, 1, "already chosen")
end)

test("passing the rest keeps earlier choices", function()
    drop(link(1)); drop(link(2)); drop(link(3))
    A:SetPreSelection(link(1), "mainspec")
    A:PassRemaining()
    eq(A.lootPool[link(1)].preSelections[world.guids.Me], "mainspec")
    eq(A.lootPool[link(2)].preSelections[world.guids.Me], "pass")
    eq(A.lootPool[link(3)].preSelections[world.guids.Me], "pass")
end)

test("members can change auto-pass but not manager settings", function()
    world.raid[1].rank = 0
    slash("autopass"); eq(ObisLootCharDB.autoPass, true)
    slash("autopass"); eq(ObisLootCharDB.autoPass, false)
    slash("lootmaster"); eq(ObisLootCharDB.isLootMaster, false)
    slash("config"); eq(world.settings, true)
    A.remoteRoll = link(1); slash("roll"); eq(world.panel, true)
end)

test("a loot master without assist can step down", function()
    world.raid[1].rank = 0
    ObisLootCharDB.isLootMaster = true
    slash("lootmaster")
    eq(ObisLootCharDB.isLootMaster, false)
    eq(sent[1] and sent[1].type, "LOOT_MASTER"); eq(sent[1].active, false)
end)

test("help lists only the commands a player can use", function()
    local lines, print_ = {}, A.Print
    A.Print = function(_, text) table.insert(lines, text) end
    world.raid[1].rank = 0; slash("help"); local member = table.concat(lines, "|")
    lines = {}; world.raid[1].rank = 2; slash("unknown"); local manager = table.concat(lines, "|")
    A.Print = print_
    eq(member:find("/ola autopass", 1, true) ~= nil, true); eq(member:find("/ola stop", 1, true), nil)
    eq(manager:find("/ola stop", 1, true) ~= nil, true)
end)

-- ===================== Debug mode =====================
print("\n=== Debug mode ===")

test("simulated loot is listed in the panel data", function()
    A:DebugSimulateLoot()
    eq(next(A.lootPool) ~= nil, true, "loot pool filled")
    for itemLink in pairs(A.lootPool) do
        eq(A.currentId.items[itemLink] ~= nil, true, "item registered")
    end
    eq(#A.currentId.dropOrder >= 2, true, "drop order filled")
end)

-- ===================== SUMMARY =====================
print(string.format("\n=== Results: %d/%d passed, %d failed ===\n", passed, passed + failed, failed))
if failed > 0 then os.exit(1) end
