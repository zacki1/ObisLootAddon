--- tests.lua - Standalone unit tests for Core.lua
--- Run with: lua tests.lua
--- Or with busted: busted tests.lua
--- No WoW client required.

local Core = dofile("Core.lua")

-- Minimal test framework
local passed, failed, total = 0, 0, 0

local function test(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("  PASS: " .. name)
    else
        failed = failed + 1
        print("  FAIL: " .. name .. " - " .. tostring(err))
    end
end

local function assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s",
            msg or "assertEqual", tostring(expected), tostring(actual)), 2)
    end
end

local function assertNil(actual, msg)
    if actual ~= nil then
        error(string.format("%s: expected nil, got %s",
            msg or "assertNil", tostring(actual)), 2)
    end
end

local function assertTrue(actual, msg)
    if not actual then
        error(string.format("%s: expected true", msg or "assertTrue"), 2)
    end
end

local function assertFalse(actual, msg)
    if actual then
        error(string.format("%s: expected false", msg or "assertFalse"), 2)
    end
end

-- Test helpers
local function makePlayer(name, guid, isMain, class)
    return {
        name   = name,
        guid   = guid or ("Player-0000-" .. name),
        isMain = isMain ~= false,
        class  = class or "WARRIOR",
    }
end

local function makeRoll(player, rollValue, rollArt)
    return {
        player  = player,
        roll    = rollValue,
        rollArt = rollArt,
    }
end

-- German locale pattern
local DE_PATTERN = "(.+) würfelt. Ergebnis: (%d+) %(1%-(%d+)%)"


-- ===================== ParseRollText =====================
print("\n=== ParseRollText ===")

test("parses mainspec roll (1-100)", function()
    local r = Core.ParseRollText("Zacki würfelt. Ergebnis: 87 (1-100)", DE_PATTERN)
    assertEqual(r.name, "Zacki", "name")
    assertEqual(r.rollValue, 87, "rollValue")
    assertEqual(r.rollArt, "mainspec", "rollArt")
end)

test("parses offspec roll (1-50)", function()
    local r = Core.ParseRollText("Healbot würfelt. Ergebnis: 42 (1-50)", DE_PATTERN)
    assertEqual(r.name, "Healbot", "name")
    assertEqual(r.rollValue, 42, "rollValue")
    assertEqual(r.rollArt, "offspec", "rollArt")
end)

test("parses transmog roll (1-10)", function()
    local r = Core.ParseRollText("Tankboi würfelt. Ergebnis: 7 (1-10)", DE_PATTERN)
    assertEqual(r.name, "Tankboi", "name")
    assertEqual(r.rollValue, 7, "rollValue")
    assertEqual(r.rollArt, "transmog", "rollArt")
end)

test("returns nil for unknown roll range", function()
    assertNil(Core.ParseRollText("Zacki würfelt. Ergebnis: 5 (1-25)", DE_PATTERN))
end)

test("returns nil for non-roll text", function()
    assertNil(Core.ParseRollText("Hello World", DE_PATTERN))
end)

test("returns nil for nil input", function()
    assertNil(Core.ParseRollText(nil, DE_PATTERN))
end)

test("handles roll value of 1", function()
    local r = Core.ParseRollText("Unlucky würfelt. Ergebnis: 1 (1-100)", DE_PATTERN)
    assertEqual(r.rollValue, 1, "rollValue")
end)

test("handles max roll value", function()
    local r = Core.ParseRollText("Lucky würfelt. Ergebnis: 100 (1-100)", DE_PATTERN)
    assertEqual(r.rollValue, 100, "rollValue")
end)


-- ===================== SortRolls =====================
print("\n=== SortRolls ===")

test("mainspec beats offspec regardless of roll value", function()
    local r1 = makeRoll(makePlayer("A"), 1, "mainspec")
    local r2 = makeRoll(makePlayer("B"), 50, "offspec")
    assertTrue(Core.SortRolls(r1, r2))
    assertFalse(Core.SortRolls(r2, r1))
end)

test("offspec beats transmog", function()
    local r1 = makeRoll(makePlayer("A"), 5, "offspec")
    local r2 = makeRoll(makePlayer("B"), 10, "transmog")
    assertTrue(Core.SortRolls(r1, r2))
end)

test("same tier: main beats alt even with lower roll", function()
    local r1 = makeRoll(makePlayer("A", nil, true), 30, "mainspec")
    local r2 = makeRoll(makePlayer("B", nil, false), 95, "mainspec")
    assertTrue(Core.SortRolls(r1, r2))
end)

test("same tier, same main status: higher roll wins", function()
    local r1 = makeRoll(makePlayer("A", nil, true), 90, "mainspec")
    local r2 = makeRoll(makePlayer("B", nil, true), 50, "mainspec")
    assertTrue(Core.SortRolls(r1, r2))
    assertFalse(Core.SortRolls(r2, r1))
end)

test("equal rolls: returns false (stable sort)", function()
    local r1 = makeRoll(makePlayer("A", nil, true), 75, "mainspec")
    local r2 = makeRoll(makePlayer("B", nil, true), 75, "mainspec")
    assertFalse(Core.SortRolls(r1, r2))
    assertFalse(Core.SortRolls(r2, r1))
end)


-- ===================== SortRoster =====================
print("\n=== SortRoster ===")

test("alphabetical sort", function()
    assertTrue(Core.SortRoster({name = "Alpha"}, {name = "Beta"}))
    assertFalse(Core.SortRoster({name = "Beta"}, {name = "Alpha"}))
end)

test("case insensitive", function()
    assertTrue(Core.SortRoster({name = "alpha"}, {name = "Beta"}))
end)

test("same name returns false", function()
    assertFalse(Core.SortRoster({name = "Alpha"}, {name = "Alpha"}))
end)


-- ===================== GetCountWins =====================
print("\n=== GetCountWins ===")

test("counts wins across multiple items", function()
    local items = {
        ["item1"] = {
            isToken = false,
            gewinner = {
                makeRoll(makePlayer("A", "guid-A"), 90, "mainspec"),
                makeRoll(makePlayer("B", "guid-B"), 80, "mainspec"),
            },
        },
        ["item2"] = {
            isToken = false,
            gewinner = {
                makeRoll(makePlayer("A", "guid-A"), 45, "offspec"),
            },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items), 1, "A mainspec")
    assertEqual(Core.GetCountWins("guid-A", "offspec", items), 1, "A offspec")
    assertEqual(Core.GetCountWins("guid-B", "mainspec", items), 1, "B mainspec")
    assertEqual(Core.GetCountWins("guid-B", "offspec", items), 0, "B no offspec")
end)

test("returns 0 for no wins", function()
    assertEqual(Core.GetCountWins("guid-X", "mainspec", {}), 0)
end)

test("returns 0 for empty gewinner lists", function()
    local items = { ["item1"] = { gewinner = {} } }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items), 0)
end)

test("isToken=true only counts token item wins", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, true), 1, "only token wins")
end)

test("isToken=false only counts non-token item wins", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 1, "only normal wins")
end)

test("isToken=nil counts all wins (no filter)", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 80, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, nil), 2, "all wins")
end)

test("token win does not inflate non-token count", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = {
                makeRoll(makePlayer("A", "guid-A"), 90, "mainspec"),
                makeRoll(makePlayer("A", "guid-A"), 80, "mainspec"),
            },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 0, "no non-token wins")
end)

test("mixed items counted correctly per filter", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 85, "mainspec") },
        },
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 70, "mainspec") },
        },
    }
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, true), 2, "2 token wins")
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, false), 1, "1 normal win")
    assertEqual(Core.GetCountWins("guid-A", "mainspec", items, nil), 3, "3 total")
end)


-- ===================== DecideRolls =====================
print("\n=== DecideRolls ===")

test("the ranking puts fewer wins before a higher roll", function()
    local lucky, waiting = makePlayer("Lucky", "guid-L"), makePlayer("Waiting", "guid-W")
    local rolls = { makeRoll(lucky, 95, "mainspec"), makeRoll(waiting, 60, "mainspec") }
    local wins = { ["guid-L"] = 2 }
    local winners, tied, ranking = Core.DecideRolls(rolls, 1, function(roll) return wins[roll.player.guid] end)
    assertEqual(winners[1].player.name, "Waiting")
    assertEqual(ranking[1].player.name, "Waiting")
    assertEqual(ranking[2].player.name, "Lucky")
    assertEqual(#tied, 0)
    assertEqual(rolls[1].player.name, "Lucky")
end)

-- ===================== ErmittleGewinner =====================
print("\n=== ErmittleGewinner ===")

test("single clear winner", function()
    local items = { ["item1"] = { isToken = false, gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 60, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 1, "winner count")
    assertEqual(winners[1].player.name, "A", "winner name")
end)

test("draw returns both players as tied", function()
    local items = { ["item1"] = { isToken = false, gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 75, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 75, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners, tied = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 0, "no certain winner")
    assertEqual(#tied, 2, "draw should return both")
end)

test("player with fewer prior wins gets priority", function()
    local items = {
        ["item1"] = {
            isToken = false,
            gewinner = {
                makeRoll(makePlayer("A", "guid-A"), 90, "mainspec"),
            },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 1, "winner count")
    assertEqual(winners[1].player.name, "B", "B wins (fewer prior wins)")
end)

test("multiple winners for multi-drop", function()
    local items = { ["item1"] = { isToken = false, gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 80, "mainspec"),
        makeRoll(makePlayer("C", "guid-C", true), 60, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 2, items)
    assertEqual(#winners, 2, "should have 2 winners")
    assertEqual(winners[1].player.name, "A")
    assertEqual(winners[2].player.name, "B")
end)

test("mainspec winner before offspec", function()
    local items = { ["item1"] = { isToken = false, gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 30, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 45, "offspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(winners[1].player.name, "A", "mainspec should win over offspec")
end)

test("empty rolls returns empty", function()
    local winners = Core.ErmittleGewinner({}, 1, {})
    assertEqual(#winners, 0)
end)

test("separate pools: token-heavy player has 0 wins for normal items", function()
    local items = {
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 95, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, false)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "A", "A wins (token wins don't count)")
end)

test("nil filter behaves like original (no regression)", function()
    local items = {
        ["item1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, nil)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "B", "B wins (A has prior win, nil counts all)")
end)

test("single roller wins automatically", function()
    local items = { ["item1"] = { gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 42, "mainspec"),
    }
    local winners = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "A")
end)

test("three-way tie returns all three", function()
    local items = { ["item1"] = { gewinner = {} } }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 75, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 75, "mainspec"),
        makeRoll(makePlayer("C", "guid-C", true), 75, "mainspec"),
    }
    local winners, tied = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 0, "no certain winner")
    assertEqual(#tied, 3, "A, B and C returned as draw")
end)

test("fewest wins beats all higher rolls, not only the neighbour", function()
    local a, b, c = makePlayer("A", "guid-A"), makePlayer("B", "guid-B"), makePlayer("C", "guid-C")
    local items = { ["old"] = { gewinner = { makeRoll(a, 1, "mainspec"), makeRoll(b, 1, "mainspec") } } }
    local rolls = { makeRoll(a, 95, "mainspec"), makeRoll(b, 90, "mainspec"), makeRoll(c, 80, "mainspec") }
    local winners, tied = Core.ErmittleGewinner(rolls, 1, items)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "C")
    assertEqual(#tied, 0)
end)

test("two items for two rollers go to both despite prior wins", function()
    local a, b = makePlayer("A", "guid-A"), makePlayer("B", "guid-B")
    local items = { ["old"] = { gewinner = { makeRoll(a, 1, "mainspec") } } }
    local winners, tied = Core.ErmittleGewinner({ makeRoll(a, 95, "mainspec"), makeRoll(b, 90, "mainspec") }, 2, items)
    assertEqual(#winners, 2)
    assertEqual(winners[1].player.name, "B", "fewer wins first")
    assertEqual(winners[2].player.name, "A")
    assertEqual(#tied, 0)
end)

test("tie at the cutoff keeps the certain winner", function()
    local rolls = {
        makeRoll(makePlayer("A", "guid-A"), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B"), 80, "mainspec"),
        makeRoll(makePlayer("C", "guid-C"), 80, "mainspec"),
    }
    local winners, tied = Core.ErmittleGewinner(rolls, 2, {})
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "A")
    assertEqual(#tied, 2)
end)

test("tie above the cutoff is not a draw", function()
    local rolls = {
        makeRoll(makePlayer("A", "guid-A"), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B"), 95, "mainspec"),
        makeRoll(makePlayer("C", "guid-C"), 80, "mainspec"),
    }
    local winners, tied = Core.ErmittleGewinner(rolls, 2, {})
    assertEqual(#winners, 2)
    assertEqual(#tied, 0)
end)

test("fewer rollers than items: everyone wins", function()
    local winners, tied = Core.ErmittleGewinner({ makeRoll(makePlayer("A", "guid-A"), 5, "transmog") }, 3, {})
    assertEqual(#winners, 1)
    assertEqual(#tied, 0)
end)

test("token wins give priority for normal items with isToken=false", function()
    local items = {
        ["normal1"] = {
            isToken = false,
            gewinner = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") },
        },
        ["token1"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("B", "guid-B"), 85, "mainspec") },
        },
        ["token2"] = {
            isToken = true,
            gewinner = { makeRoll(makePlayer("B", "guid-B"), 80, "mainspec") },
        },
    }
    local rolls = {
        makeRoll(makePlayer("A", "guid-A", true), 95, "mainspec"),
        makeRoll(makePlayer("B", "guid-B", true), 90, "mainspec"),
    }
    table.sort(rolls, Core.SortRolls)
    local winners = Core.ErmittleGewinner(rolls, 1, items, false)
    assertEqual(#winners, 1)
    assertEqual(winners[1].player.name, "B", "B wins (0 normal wins vs A's 1)")
end)


-- ===================== HasAlreadyRolled =====================
print("\n=== HasAlreadyRolled ===")

test("detects existing roll", function()
    local rolls = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") }
    assertTrue(Core.HasAlreadyRolled("guid-A", rolls))
end)

test("returns false for new player", function()
    local rolls = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") }
    assertFalse(Core.HasAlreadyRolled("guid-B", rolls))
end)

test("returns false for empty rolls", function()
    assertFalse(Core.HasAlreadyRolled("guid-A", {}))
end)


-- ===================== IsRerollEligible =====================
print("\n=== IsRerollEligible ===")

test("eligible if in previous winners", function()
    local winners = {
        makeRoll(makePlayer("A", "guid-A"), 90, "mainspec"),
        makeRoll(makePlayer("B", "guid-B"), 80, "mainspec"),
    }
    assertTrue(Core.IsRerollEligible("guid-A", winners))
    assertTrue(Core.IsRerollEligible("guid-B", winners))
end)

test("not eligible if not in previous winners", function()
    local winners = { makeRoll(makePlayer("A", "guid-A"), 90, "mainspec") }
    assertFalse(Core.IsRerollEligible("guid-C", winners))
end)

test("not eligible with empty winners", function()
    assertFalse(Core.IsRerollEligible("guid-A", {}))
end)


-- ===================== IsManager =====================
print("\n=== IsManager ===")

test("rank 2 (leader) is manager", function()
    assertTrue(Core.IsManager(2))
end)

test("rank 1 (assist) is manager", function()
    assertTrue(Core.IsManager(1))
end)

test("rank 0 (member) is not manager", function()
    assertFalse(Core.IsManager(0))
end)

test("nil rank is not manager", function()
    assertFalse(Core.IsManager(nil))
end)

-- ===================== IsLootRelevant =====================
print("\n=== IsLootRelevant ===")

test("epic quality is relevant at default threshold", function()
    assertTrue(Core.IsLootRelevant(4, 4))
end)

test("rare quality is not relevant at epic threshold", function()
    assertFalse(Core.IsLootRelevant(3, 4))
end)

test("legendary quality is relevant at epic threshold", function()
    assertTrue(Core.IsLootRelevant(5, 4))
end)

test("nil quality returns false", function()
    assertFalse(Core.IsLootRelevant(nil, 4))
end)

-- ===================== HasSetBonusPriority =====================
print("\n=== HasSetBonusPriority ===")

test("0 pieces: no bonus to complete", function()
    assertFalse(Core.HasSetBonusPriority(0))
end)

test("1 piece: completing 2pc", function()
    assertTrue(Core.HasSetBonusPriority(1))
end)

test("2 pieces: already have 2pc, not at 4pc threshold", function()
    assertFalse(Core.HasSetBonusPriority(2))
end)

test("3 pieces: completing 4pc", function()
    assertTrue(Core.HasSetBonusPriority(3))
end)

test("4 pieces: already have 4pc", function()
    assertFalse(Core.HasSetBonusPriority(4))
end)

test("5+ pieces: no bonus to complete", function()
    assertFalse(Core.HasSetBonusPriority(5))
end)


-- ===================== BuildPreRollSummary =====================
print("\n=== BuildPreRollSummary ===")

test("empty selections returns empty string", function()
    assertEqual(Core.BuildPreRollSummary({}), "")
end)

test("single mainspec", function()
    assertEqual(Core.BuildPreRollSummary({ ["guid-A"] = "mainspec" }), "1 MS")
end)

test("mixed selections", function()
    local sel = {
        ["guid-A"] = "mainspec",
        ["guid-B"] = "mainspec",
        ["guid-C"] = "offspec",
        ["guid-D"] = "transmog",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "2 MS, 1 OS, 1 TMog")
end)

test("all pass", function()
    local sel = {
        ["guid-A"] = "pass",
        ["guid-B"] = "pass",
        ["guid-C"] = "pass",
        ["guid-D"] = "pass",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "4 Pass")
end)

test("unknown selection key is silently ignored", function()
    local sel = {
        ["guid-A"] = "mainspec",
        ["guid-B"] = "bogus",
    }
    assertEqual(Core.BuildPreRollSummary(sel), "1 MS")
end)

-- ===================== ComputeWeekStart =====================
print("\n=== ComputeWeekStart ===")

test("known timestamp mid-week", function()
    local serverTime = 1742900000
    local sixDays = 6 * 24 * 60 * 60
    local expected = serverTime + sixDays - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, sixDays), expected)
end)

test("just after reset (secondsUntilReset ~ 7 days)", function()
    local serverTime = 1742900000
    local almostSevenDays = 7 * 24 * 60 * 60 - 60
    local expected = serverTime + almostSevenDays - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, almostSevenDays), expected)
    assertTrue(expected < serverTime, "weekStart before serverTime")
end)

test("just before reset (secondsUntilReset ~ 0)", function()
    local serverTime = 1742900000
    local almostZero = 60
    local expected = serverTime + almostZero - (7 * 24 * 60 * 60)
    assertEqual(Core.ComputeWeekStart(serverTime, almostZero), expected)
    assertTrue(serverTime - expected > 6 * 24 * 60 * 60, "weekStart ~7 days ago")
end)

-- ===================== CheckArmorEligibility =====================
print("\n=== CheckArmorEligibility ===")

test("Warrior can equip Plate", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Plate"))
end)

test("Warrior can equip Platte (German)", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Platte"))
end)

test("Warrior cannot equip Leather", function()
    assertFalse(Core.CheckArmorEligibility("WARRIOR", "Leather"))
end)

test("Mage can equip Cloth", function()
    assertTrue(Core.CheckArmorEligibility("MAGE", "Cloth"))
end)

test("Mage can equip Stoff (German)", function()
    assertTrue(Core.CheckArmorEligibility("MAGE", "Stoff"))
end)

test("any class can equip non-armor (Miscellaneous)", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", "Miscellaneous"))
end)

test("unknown class returns true (safe fallback)", function()
    assertTrue(Core.CheckArmorEligibility("BARD", "Plate"))
end)

test("nil className returns true", function()
    assertTrue(Core.CheckArmorEligibility(nil, "Plate"))
end)

test("empty itemSubType returns true", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", ""))
end)

test("nil itemSubType returns true", function()
    assertTrue(Core.CheckArmorEligibility("WARRIOR", nil))
end)

-- ===================== ExtractItemID =====================
print("\n=== ExtractItemID ===")

test("extracts itemID from a standard link", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Test Item]|r"
    assertEqual(Core.ExtractItemID(link), "12345")
end)

test("extracts itemID from a link with bonus IDs", function()
    local link = "|Hitem:98765:0:0:0:0:0:0:0:80:0:0:0:3:1808:40:42|h[Fancy Helm]|r"
    assertEqual(Core.ExtractItemID(link), "98765")
end)

test("returns nil for malformed string", function()
    assertNil(Core.ExtractItemID("not a link"))
end)

test("returns nil for nil input", function()
    assertNil(Core.ExtractItemID(nil))
end)

-- ===================== CountBonusIDs =====================
print("\n=== CountBonusIDs ===")

test("returns 0 for a link with 0 bonus IDs", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 0)
end)

test("returns 3 for a link with 3 bonus IDs", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:3:1808:40:42|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 3)
end)

test("returns 1 for a link with 1 bonus ID", function()
    local link = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:1:41|h[Test Item]|r"
    assertEqual(Core.CountBonusIDs(link), 1)
end)

test("returns 0 for malformed string", function()
    assertEqual(Core.CountBonusIDs("bad"), 0)
end)

test("returns 0 for nil input", function()
    assertEqual(Core.CountBonusIDs(nil), 0)
end)

-- ===================== AssignVariantsToWinners =====================
print("\n=== AssignVariantsToWinners ===")

test("assigns best variant to highest-priority winner", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local bob = makePlayer("Bob", "guid-B", true)
    local winners = {
        makeRoll(alice, 90, "mainspec"),
        makeRoll(bob, 50, "mainspec"),
    }
    local variants = {
        { link = "plain-link", bonusCount = 3 },
        { link = "leech-link", bonusCount = 5 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "leech-link", "Alice gets best")
    assertEqual(winners[2].variantLink, "plain-link", "Bob gets plain")
end)

test("single winner gets best variant", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    local variants = {
        { link = "plain-link", bonusCount = 2 },
        { link = "socket-link", bonusCount = 4 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "socket-link", "gets best")
end)

test("empty variants sets no variantLink", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    Core.AssignVariantsToWinners(winners, {})
    assertNil(winners[1].variantLink)
end)

test("more winners than variants: extras get no variantLink", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local bob = makePlayer("Bob", "guid-B", true)
    local winners = {
        makeRoll(alice, 90, "mainspec"),
        makeRoll(bob, 50, "mainspec"),
    }
    local variants = {
        { link = "only-link", bonusCount = 3 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(winners[1].variantLink, "only-link")
    assertNil(winners[2].variantLink)
end)

test("does not mutate variants array order", function()
    local alice = makePlayer("Alice", "guid-A", true)
    local winners = { makeRoll(alice, 90, "mainspec") }
    local variants = {
        { link = "plain", bonusCount = 2 },
        { link = "best", bonusCount = 5 },
    }
    Core.AssignVariantsToWinners(winners, variants)
    assertEqual(variants[1].link, "plain", "original order preserved")
    assertEqual(variants[2].link, "best", "original order preserved")
end)

-- ===================== FindGroupKey =====================
print("\n=== FindGroupKey ===")

local HELM = "|Hitem:12345:0:0:0:0:0:0:0:80:0:0:0:0|h[Helm]|r"
local HELM_ITEMS = { [HELM] = { bossName = "Boss", difficulty = 15 } }

test("finds variant of the same boss and difficulty", function()
    assertEqual(Core.FindGroupKey("12345", HELM_ITEMS, "Boss", 15), HELM)
end)

test("ignores other item, boss, difficulty or non-pending entries", function()
    assertNil(Core.FindGroupKey("99999", HELM_ITEMS, "Boss", 15))
    assertNil(Core.FindGroupKey("12345", HELM_ITEMS, "Other", 15))
    assertNil(Core.FindGroupKey("12345", HELM_ITEMS, "Boss", 16))
    assertNil(Core.FindGroupKey("12345", HELM_ITEMS, "Boss", 15, {}))
end)

test("returns nil without boss or itemID", function()
    assertNil(Core.FindGroupKey("12345", HELM_ITEMS, nil, 15))
    assertNil(Core.FindGroupKey(nil, HELM_ITEMS, "Boss", 15))
end)

-- ===================== PruneHistory =====================
print("\n=== PruneHistory ===")

test("sorts newest first across both key formats", function()
    local ids = Core.SortedRaidIds({ ["W-2026-04-01"] = {}, ["Der Traumriss-14-2026-03-21"] = {}, ["W-2026-03-11"] = {} })
    assertEqual(ids[1], "W-2026-04-01")
    assertEqual(ids[2], "Der Traumriss-14-2026-03-21")
    assertEqual(ids[3], "W-2026-03-11")
end)

test("keeps only the newest weeks", function()
    local history = {}
    for day = 10, 29 do history["W-2026-01-" .. day] = {} end
    Core.PruneHistory(history, 12)
    assertEqual(#Core.SortedRaidIds(history), 12)
    assertTrue(history["W-2026-01-29"])
    assertTrue(history["W-2026-01-18"])
    assertNil(history["W-2026-01-17"])
end)

test("never deletes the current raid", function()
    local history = { ["W-2026-01-01"] = {}, ["W-2026-02-01"] = {} }
    Core.PruneHistory(history, 1, "W-2026-01-01")
    assertTrue(history["W-2026-01-01"])
end)

test("short history stays untouched", function()
    local history = { ["W-2026-01-01"] = {}, ["W-2026-02-01"] = {} }
    Core.PruneHistory(history, 12)
    assertEqual(#Core.SortedRaidIds(history), 2)
end)

-- ===================== PANEL DATA =====================
print("\n=== Panel data ===")

test("pre-selections are counted", function()
    local counts = Core.CountPreSelections({ a = "mainspec", b = "pass", x = "mainspec" })
    assertEqual(counts.mainspec, 2)
    assertEqual(counts.pass, 1)
    assertEqual(counts.offspec, 0)
end)

test("possible upgrade: higher level or higher track is enough", function()
    local drop = { level = 700, maxLevel = 720 }
    local function possible(...) return Core.IsPossibleUpgrade(drop, { ... }) end
    assertTrue(possible({ level = 690, maxLevel = 730 }))   -- higher level, lower track
    assertTrue(possible({ level = 710, maxLevel = 715 }))   -- lower level, higher track
    assertTrue(possible({ level = 700, maxLevel = 720 }))   -- equal
    assertFalse(possible({ level = 700, maxLevel = 730 }))
    assertFalse(possible({ level = 710, maxLevel = 720 }))
    assertFalse(possible({ level = 710, maxLevel = 730 }))
    assertTrue(possible())                                  -- empty slot
    assertTrue(possible({ level = 710, maxLevel = 730 }, { level = 690, maxLevel = 710 }))  -- weaker ring
end)

test("candidates: a choice in the addon beats the estimate", function()
    local members = { a = "MAGE", b = "MAGE", c = "ROGUE", d = "MAGE" }
    local candidates = Core.FindCandidates(members, { b = "pass", c = "transmog", gone = "mainspec" },
        function(guid, class) return class == "MAGE", guid == "d" end)
    assertEqual(#candidates, 3)
    assertEqual(candidates[1].guid .. candidates[2].guid .. candidates[3].guid, "acd")
    assertTrue(candidates[3].unknown)
    local waiting = Core.FindWaiting(candidates, { { player = { guid = "a" } } })
    assertEqual(#waiting, 2)
end)

test("names are split into chat messages", function()
    local messages = Core.PackNames({ "Anna", "Bob", "Cleo" }, 9)
    assertEqual(#messages, 2)
    assertEqual(messages[1], "Anna, Bob")
    assertEqual(messages[2], "Cleo")
    assertEqual(#Core.PackNames({}, 9), 0)
end)

test("open loot comes first, then the newest boss", function()
    local order = Core.OrderBosses({ "A", "B", "C", "D" }, function(name) return name == "B" end)
    assertEqual(table.concat(order, ","), "B,D,C,A")
end)

-- ===================== SUMMARY =====================
print(string.format("\n=== Results: %d/%d passed, %d failed ===\n", passed, total, failed))
if failed > 0 then os.exit(1) end
