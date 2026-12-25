--- tests_panel.lua - Builds the loot panel with the real AceGUI on mocked frames.
--- WoW never frees frames, so repeated rebuilds must not create new ones.
--- Run with: lua tests_panel.lua

strmatch=string.match; format=string.format; unpack=unpack or table.unpack; loadstring=loadstring or load
tinsert=table.insert tremove=table.remove wipe=function(t) for k in pairs(t) do t[k]=nil end return t end table.wipe=wipe
strtrim=function(s) return s end; date=os.date; debugstack=function() return "" end
REPORTED={}
geterrorhandler=function() return function(e) table.insert(REPORTED,e) end end
FRAMES=0
local function obj(kind)
  local o={w=100,h=20,scripts={},shown=true,hooks=0}
  local m={}
  function m:GetWidth() return self.w end function m:GetHeight() return self.h end
  function m:SetWidth(w) self.w=w end function m:SetHeight(h) self.h=h end function m:SetSize(w,h) self.w=w self.h=h end
  function m:GetStringHeight() return 12 end function m:GetStringWidth() return 50 end
  function m:SetText(t) self.t=t end function m:GetText() return self.t end
  function m:SetTexture(t) self.tex=t end function m:GetTexture() return self.tex end
  function m:SetScript(n,f) self.scripts[n]=f end function m:GetScript(n) return self.scripts[n] end
  function m:HookScript(n,f) HOOKS=(HOOKS or 0)+1; self.hooked=self.hooked or {}; self.hooked[n]=f end
  function m:Show() self.shown=true end function m:Hide() self.shown=false end
  function m:IsShown() return self.shown end function m:IsVisible() return self.shown end
  function m:GetName() return self.name end function m:GetParent() return self.p or obj("x") end
  function m:GetFrameLevel() return 1 end function m:GetChildren() end function m:GetRegions() end
  function m:GetNumPoints() return 0 end function m:GetFont() return "f",12,"" end function m:GetEffectiveScale() return 1 end
  function m:GetValue() return 0 end function m:GetFrameStrata() return "HIGH" end
  function m:CreateTexture() return obj("t") end function m:CreateFontString(n) local f=obj("f") f.name=n if n then _G[n]=f end return f end
  for _,n in ipairs{"GetNormalTexture","GetPushedTexture","GetHighlightTexture","GetDisabledTexture","GetFontString"} do m[n]=function(s) s["_"..n]=s["_"..n] or obj("t") return s["_"..n] end end
  return setmetatable(o,{__index=function(_,k) if m[k] then return m[k] end if type(k)=="string" and k:match("^%u%l") then return function() end end end})
end
CreateFrame=function(_,name,parent) FRAMES=FRAMES+1; local f=obj("F"); f.name=name; f.p=parent
  if name then _G[name]=f; for _,s in ipairs{"Left","Middle","Right","Button","Text","Icon"} do _G[name..s]=obj("t") end end return f end
CreateFont=function() return obj("font") end
UISpecialFrames={}; tContains=function(t,v) for _,x in ipairs(t) do if x==v then return true end end return false end
UIParent=obj("F"); GameTooltip=obj("F"); GameFontNormal=obj("f"); GameFontHighlightSmall=obj("f"); GameFontHighlight=obj("f"); CLOSE="Close"
PlaySound=function()end GetCursorInfo=function()end hooksecurefunc=function()end GetTime=os.clock
TIMERS={}
C_Timer={After=function(_,f) table.insert(TIMERS,f) end,NewTicker=function() return {Cancel=function()end} end}
local L="libs/Ace3/"
dofile(L.."LibStub/LibStub.lua"); dofile(L.."AceGUI-3.0/AceGUI-3.0.lua")
for _,w in ipairs{"AceGUIContainer-Frame","AceGUIContainer-ScrollFrame","AceGUIContainer-SimpleGroup","AceGUIWidget-Label","AceGUIWidget-InteractiveLabel","AceGUIWidget-Button","AceGUIWidget-Heading","AceGUIWidget-DropDown-Items","AceGUIWidget-DropDown","AceGUIWidget-CheckBox"} do dofile(L.."AceGUI-3.0/widgets/"..w..".lua") end
RAID_CLASS_COLORS=setmetatable({},{__index=function() return {WrapTextInColorCode=function(_,n) return "|cffffffff"..n.."|r" end} end})
Item={CreateFromItemLink=function() return {GetItemIcon=function() return 1 end} end}
UnitGUID=function() return "Player-1-00000001" end; UnitName=function() return "Me" end; GetRealmName=function() return "R" end
UnitIsGroupLeader=function() return true end; CheckInteractDistance=function()end
GetPlayerInfoByGUID=function(g) if g==UNKNOWN then return nil end return "x","MAGE","","",1,"P"..g:sub(-2),"" end
ObisLootAddonDB={MainRoster={}}; ObisLootCharDB={History={},Ids={}}
A={Interface={},Player={},lootPool={},rerollArchive={},currentId={id=0,raidId="W",items={},roster={},dropOrder={}}}
ObisLootAddon=A; A.IsManager=function() return MANAGER end; A.IsTraded=function()end; A.IsInTradeRange=function()end; A.SaveId=function()end
A.GetCandidates=function() return CANDIDATES or {} end
A.GetReminderNames=function() return REMIND or {} end
A.GetWins=function() return WINS or 0 end; A.IsCountdownRunning=function() return false end; A.GetNextItem=function() return NEXT end
A.IsRolling=function(self) local d=self.currentItem and self.currentId.items[self.currentItem]; return self.currentItem~=nil and not (d and d.drawCandidates) end
A.Core=dofile("Core.lua"); loadfile("player.lua")("x",{}) ; dofile("UIHelpers.lua"); dofile("BossLootPanel.lua"); dofile("SettingsGUI.lua")
function A:GetMemberListOfCurrentId()
  local list,order={}, {}
  for guid,p in pairs(self.currentId.roster) do list[guid]=self:GetPlayer(guid,p):GetColoredName(); order[#order+1]=guid end
  return list,order
end
local function g(i) return ("Player-1-%08X"):format(i) end
for i=1,30 do A.currentId.roster[g(i)]=A:GetPlayer(g(i)) end
for i=1,20 do local l="|Hitem:"..i..":|h[I]|h|r"; local rolls={} for p=1,15 do rolls[p]={player=A:GetPlayer(g(p)),roll=p,rollArt="mainspec"} end
  A.currentId.items[l]={count=1,gewinner={{player=A:GetPlayer(g(i)),roll=90,rollArt="mainspec"}},rolls=rolls,bossName="B"..i%5}; A.currentId.dropOrder[i]=l end

local passed, failed = 0, 0
local function test(name, fn)
    REPORTED = {}
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else failed = failed + 1 end
    print((ok and "  PASS: " or "  FAIL: ") .. name .. (ok and "" or " - " .. tostring(err)))
end
---Run queued C_Timer.After callbacks
local function flush()
    while #TIMERS > 0 do
        local pending = TIMERS
        TIMERS = {}
        for _, callback in ipairs(pending) do callback() end
    end
end
local function rebuild() pcall(A.UpdateBossPanel, A); pcall(flush) end
---Frames and hooks created by 5 rebuilds after a warm-up
local function growth()
    rebuild(); rebuild()
    local frames, hooks = FRAMES, HOOKS or 0
    for _ = 1, 5 do rebuild() end
    return FRAMES - frames, (HOOKS or 0) - hooks
end

print("\n=== Boss panel ===")
A.currentItem = "none"

for _, manager in ipairs({ true, false }) do
    local role = manager and "manager" or "viewer"
    test("rebuilds reuse all frames (" .. role .. ")", function()
        MANAGER = manager
        local frames, hooks = growth()
        assert(frames == 0, frames .. " new frames")
        assert(hooks == 0, hooks .. " new hooks")
        assert(#REPORTED == 0, tostring(REPORTED[1]))
    end)
    test("a row that fails to build does not leak frames (" .. role .. ")", function()
        MANAGER = manager
        local broken = A.currentId.dropOrder[20]
        local isTraded = A.IsTraded
        A.IsTraded = function(_, link) if link == broken then error("broken row") end end
        local frames = growth()
        A.IsTraded = isTraded
        assert(frames == 0, frames .. " new frames")
        assert(#REPORTED == (manager and 1 or 0), "error reported once, got " .. #REPORTED)
    end)
end

test("an unknown winner does not break the panel", function()
    MANAGER, UNKNOWN = false, A.currentId.items[A.currentId.dropOrder[20]].gewinner[1].player.guid
    ObisLootAddonDB.MainRoster[UNKNOWN] = nil
    local frames = growth()
    UNKNOWN = nil
    assert(frames == 0, frames .. " new frames")
    assert(#REPORTED == 0, tostring(REPORTED[1]))
end)

test("a burst of updates causes one rebuild", function()
    MANAGER = false
    rebuild()
    local original, count = A.RebuildBossPanel, 0
    A.RebuildBossPanel = function(self) count = count + 1; original(self) end
    for _ = 1, 25 do A:UpdateBossPanel() end
    flush()
    A.RebuildBossPanel = original
    assert(count == 1, count .. " rebuilds")
end)

test("own clicks replace a waiting update and rebuild once", function()
    local original, after, count, delays = A.RebuildBossPanel, C_Timer.After, 0, {}
    A.RebuildBossPanel = function() count = count + 1 end
    C_Timer.After = function(delay, f) table.insert(delays, delay); after(delay, f) end
    A:UpdateBossPanel()
    A:UpdateBossPanel(true)
    A:UpdateBossPanel(true)
    A:UpdateBossPanel()
    flush()
    A.RebuildBossPanel, C_Timer.After = original, after
    assert(count == 1, count .. " rebuilds")
    assert(#delays == 2 and delays[2] == 0, "click does not wait")
end)

test("a pre-selection only refreshes its own row", function()
    MANAGER = true
    local link = A.currentId.dropOrder[1]
    local item = A.currentId.items[link]
    local winners = item.gewinner
    item.gewinner = {}
    A.lootPool[link] = { rollIDs = {}, count = 1, preSelections = {} }
    rebuild()
    local original, rebuilds = A.RebuildBossPanel, 0
    A.RebuildBossPanel = function() rebuilds = rebuilds + 1 end
    A.lootPool[link].preSelections[g(1)] = "offspec"
    A:UpdatePreSelection(link)
    flush()
    assert(rebuilds == 0, "row updated in place")
    A:UpdatePreSelection("|Hitem:999:|h[not shown]|h")
    flush()
    assert(rebuilds == 1, "unknown rows still rebuild")
    A.lootPool[link] = { rollIDs = {}, count = 1, preSelections = {} }
    A:UpdatePreSelection(link)
    flush()
    assert(rebuilds == 2, "a replaced entry rebuilds")
    A.RebuildBossPanel = original
    A.lootPool[link], item.gewinner = nil, winners
    rebuild()
end)

test("a running roll names who is missing and blocks other rolls", function()
    MANAGER = true
    local rolling, other = A.currentId.dropOrder[1], A.currentId.dropOrder[2]
    local winners, rolls = A.currentId.items[rolling].gewinner, A.currentId.items[rolling].rolls
    A.currentId.items[rolling].gewinner, A.currentId.items[rolling].rolls = {}, {}
    A.lootPool[other] = { rollIDs = {}, count = 1, preSelections = {} }
    A.currentItem = rolling
    A.lootPool[rolling] = { rollIDs = {}, count = 1, preSelections = {} }
    A.currentId.items[rolling].rolls = { { player = A:GetPlayer(g(1)), roll = 85, rollArt = "mainspec" } }
    WINS, NEXT, A.invalidRolls = 1, other, { [g(2)] = 20, [g(3)] = false }
    CANDIDATES, REMIND = { { guid = g(1) }, { guid = g(2), unknown = true } }, { "x" }
    local texts, disabled = {}, {}
    local function walk(widget)
        for _, child in ipairs(widget.children or {}) do
            local region = child.type == "Button" and child.text or child.type == "Label" and child.label
            local text = region and region:GetText()
            if type(text) == "string" then texts[#texts + 1] = text; disabled[text] = child.disabled end
            walk(child)
        end
    end
    local AceGUI = LibStub("AceGUI-3.0")
    local create, root = AceGUI.Create, nil
    AceGUI.Create = function(self, kind) local w = create(self, kind); if kind == "ScrollFrame" and not root then root = w end; return w end
    rebuild()
    AceGUI.Create = create
    walk(root)
    local all = table.concat(texts, "~")
    A.currentItem, A.lootPool[other], CANDIDATES, REMIND = nil, nil, nil, nil
    A.lootPool[rolling], WINS, NEXT, A.invalidRolls = nil, nil, nil, nil
    A.currentId.items[rolling].gewinner, A.currentId.items[rolling].rolls = winners, rolls
    rebuild()
    assert(all:find("1 von 2 möglichen gewürfelt", 1, true), all)
    assert(all:find("1 Gewinn", 1, true), "earlier wins")
    assert(all:find("(1-20)", 1, true), "wrong range")
    assert(all:find("Beim Drop nicht dabei", 1, true), "late joiner")
    assert(all:find("Beenden & nächstes Item", 1, true), "next item")
    assert(all:find("Noch 10 Sekunden", 1, true), "countdown")
    assert(#REPORTED == 0, tostring(REPORTED[1]))
    assert(all:find("Im Chat erinnern", 1, true), "reminder")
    assert(all:find("2 möglich", 1, true), "count in the pending row")
    assert(disabled["Roll"] == true, "other rolls are blocked")
end)

test("an open dropdown delays the rebuild until it is closed", function()
    MANAGER = true
    local AceGUI = LibStub("AceGUI-3.0")
    local create, dropdown = AceGUI.Create, nil
    A.currentItem = A.currentId.dropOrder[1]
    AceGUI.Create = function(self, kind) local w = create(self, kind); if kind == "Dropdown" then dropdown = w end; return w end
    rebuild()
    AceGUI.Create = create
    assert(dropdown, "winner dropdown exists")
    local releases = 0
    local release = AceGUI.Release
    AceGUI.Release = function(self, w) releases = releases + 1; return release(self, w) end
    dropdown:Fire("OnOpened")
    A:UpdateBossPanel(); flush()
    assert(releases == 0, "kept while open")
    dropdown:Fire("OnClosed"); flush()
    AceGUI.Release = release
    assert(releases > 0, "rebuilt after closing")
    A.currentItem = nil
end)

test("the roll list marks who is ahead", function()
    MANAGER = true
    local link = A.currentId.dropOrder[1]
    local item = A.currentId.items[link]
    local winners, rolls, getWins = item.gewinner, item.rolls, A.GetWins
    item.gewinner = {}
    item.rolls = { { player = A:GetPlayer(g(1)), roll = 95, rollArt = "mainspec" }, { player = A:GetPlayer(g(2)), roll = 60, rollArt = "mainspec" } }
    A.GetWins = function(_, roll) return roll.roll == 95 and 2 or 0 end
    A.currentItem = link
    local AceGUI = LibStub("AceGUI-3.0")
    local create, labels = AceGUI.Create, {}
    AceGUI.Create = function(self, kind) local w = create(self, kind); if kind == "Label" then labels[#labels + 1] = w end; return w end
    rebuild()
    AceGUI.Create = create
    local order = {}
    for _, label in ipairs(labels) do
        local text = label.label:GetText()
        if type(text) == "string" and text:find("MS %d") then order[#order + 1] = text end
    end
    item.gewinner, item.rolls, A.GetWins, A.currentItem = winners, rolls, getWins, nil
    rebuild()
    assert(order[1]:find("MS 60", 1, true) and order[1]:find("führt", 1, true), order[1])
    assert(order[2]:find("MS 95", 1, true) and not order[2]:find("führt", 1, true), order[2])
end)

test("the pass button counts down with each choice", function()
    MANAGER = false
    local a, b = A.currentId.dropOrder[1], A.currentId.dropOrder[2]
    for _, link in ipairs({ a, b }) do A.lootPool[link] = { rollIDs = {}, count = 1, preSelections = {} } end
    local AceGUI = LibStub("AceGUI-3.0")
    local create, buttons = AceGUI.Create, {}
    AceGUI.Create = function(self, kind) local w = create(self, kind); if kind == "Button" then buttons[#buttons + 1] = w end; return w end
    rebuild()
    AceGUI.Create = create
    local pass = buttons[1]
    local before = pass.text:GetText()
    A.lootPool[a].preSelections[UnitGUID("player")] = "mainspec"
    A:UpdatePreSelection(a)
    local after = pass.text:GetText()
    A.lootPool[a], A.lootPool[b] = nil, nil
    rebuild()
    assert(before == "Rest passen (2)" and after == "Rest passen (1)", tostring(before) .. " / " .. tostring(after))
    assert(#REPORTED == 0, tostring(REPORTED[1]))
end)

test("settings show the saved state and lock manager options", function()
    MANAGER = false
    ObisLootCharDB.autoPass = true
    local AceGUI = LibStub("AceGUI-3.0")
    local create, boxes = AceGUI.Create, {}
    AceGUI.Create = function(self, kind) local w = create(self, kind); if kind == "CheckBox" then boxes[#boxes + 1] = w end; return w end
    A:ToggleSettings()
    AceGUI.Create = create
    assert(boxes[1].disabled and boxes[2].disabled and not boxes[3].disabled, "locked for members")
    assert(boxes[3]:GetValue() == true, "saved value")
    ObisLootCharDB.autoPass = false
    A:RefreshSettings()
    assert(boxes[3]:GetValue() == false, "follows changes")
    A:ToggleSettings()
    A:RefreshSettings()  -- closed: must not touch released widgets
end)

test("reopening the panel adds no hooks or frames", function()
    A:ToggleBossPanel(); A:ToggleBossPanel()
    local frames, hooks = FRAMES, HOOKS
    for _ = 1, 4 do A:ToggleBossPanel() end
    assert(FRAMES == frames and HOOKS == hooks, "frames or hooks grew")
end)

test("selected history raid survives a rebuild", function()
    A.currentItem = nil
    ObisLootCharDB.History = { W = A.currentId, ["W-2026-01-07"] = { items = {}, roster = {} } }
    local AceGUI = LibStub("AceGUI-3.0")
    local create, dropdown = AceGUI.Create, nil
    AceGUI.Create = function(self, widgetType)
        local widget = create(self, widgetType)
        if widgetType == "Dropdown" then dropdown = dropdown or widget end
        return widget
    end
    rebuild()
    assert(dropdown, "history dropdown exists")
    assert(dropdown:GetValue() == "W", "opens on the current week")
    dropdown:Fire("OnValueChanged", "W-2026-01-07")
    flush()
    dropdown = nil
    rebuild()
    AceGUI.Create = create
    assert(dropdown:GetValue() == "W-2026-01-07", tostring(dropdown:GetValue()))
end)

test("dragging the window size lays out the rows only afterwards", function()
    local AceGUI = LibStub("AceGUI-3.0")
    local create, createFrame = AceGUI.Create, CreateFrame
    local mouseDown, watcher, scroll = true, nil, nil
    IsMouseButtonDown = function() return mouseDown end
    local window = create(AceGUI, "Frame")
    window.frame = createFrame("Frame")  -- not hooked yet
    window:SetLayout("Fill")
    CreateFrame = function(...) watcher = createFrame(...) return watcher end
    A.UIHelpers.DeferLayoutOnResize(window)
    CreateFrame = createFrame
    scroll = create(AceGUI, "ScrollFrame")
    window:AddChild(scroll)

    local passes = 0
    scroll.LayoutFunc = function() passes = passes + 1 end
    local function frames(n) for _ = 1, n do if watcher.shown then watcher.scripts.OnUpdate(watcher, 0.2) end end end
    local function resize()
        window.frame.hooked.OnSizeChanged()
        scroll:DoLayout()  -- AceGUI does this on every size change
    end

    for _ = 1, 10 do resize(); frames(1) end
    frames(5)
    assert(passes == 0, passes .. " passes while the button is held")
    mouseDown = false
    for _ = 1, 10 do resize(); frames(1) end
    assert(passes == 0, passes .. " passes between slow frames")
    frames(5)
    assert(passes == 2, passes .. " passes after dragging")  -- see LayoutRows
    assert(not scroll.LayoutPaused and not window.LayoutPaused, "layout resumed")

    -- Closing during a resize must not touch the released widgets
    resize()
    window:SetUserData("olaDeferLayout", nil)
    frames(5)
    assert(passes == 2 and not watcher.shown, "stopped after closing")
end)

test("a boss fight hides the panel and brings it back", function()
    A.currentItem = nil
    local opened
    local toggle = A.ToggleBossPanel
    A.ToggleBossPanel = function(self) opened = not opened; toggle(self) end
    A:HidePanelForFight()  -- closes it if a previous test left it open
    A:RestorePanelAfterFight()
    opened = nil
    A:HidePanelForFight()
    assert(opened == true, "closed at the pull")
    A.currentItem = A.currentId.dropOrder[1]
    rebuild()
    assert(opened == true, "stays closed during the fight")
    A:RestorePanelAfterFight()
    assert(opened == false, "reopened after the fight")
    A.ToggleBossPanel, A.currentItem = toggle, nil
end)

test("window size and position are saved, shared frames are restored", function()
    local AceGUI = LibStub("AceGUI-3.0")
    local window = AceGUI:Create("Frame")
    local bounds
    window.frame.SetResizeBounds = function(_, w, h) bounds = w .. "x" .. h end
    local strata
    window.frame.SetFrameStrata = function(_, value) strata = value end
    local size = { width = 520, height = 400, minWidth = 480, minHeight = 200 }
    A.UIHelpers.SetupWindow(window, "TestWindow", size)
    local saved = ObisLootCharDB.windows.TestWindow
    assert(window.status == saved and saved.width == 520, "status table is saved")
    assert(bounds == "480x200" and TestWindow == window.frame, "set up")
    assert(strata == nil, "window stays on the layer of its AceGUI content")
    window:Release()
    assert(bounds == "400x200" and TestWindow == nil, "restored")
    assert(ObisLootCharDB.windows.TestWindow == saved and saved.width == 520, "kept after closing")
end)

test("released buttons get their AceGUI padding back", function()
    local AceGUI = LibStub("AceGUI-3.0")
    local button = AceGUI:Create("Button")
    local padding, wrap
    button.text = { ClearAllPoints = function() end, SetText = function() end,
        SetPoint = function(_, point, x) if point == "TOPLEFT" then padding = x end end,
        SetWordWrap = function(_, value) wrap = value end }
    A.UIHelpers.CompactButton(button)
    assert(padding == 4 and wrap == false, "compact")
    button:Release()
    assert(padding == 15 and wrap == true, "restored")
end)


print(string.format("\n=== Results: %d/%d passed, %d failed ===\n", passed, passed + failed, failed))
if failed > 0 then os.exit(1) end
