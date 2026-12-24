-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: tests/lua/support/RouteSteps.lua

-- The route levels the fastest (owner, 2026-12-03: "I want to level the fastest"): the walk leaves gray quests and
-- accepts of quests the player abandoned; Realign goes to a full-experience quest already in the log first and never
-- into a guide that is mostly gray ahead; a flight path stop is only on the way when it serves the player's map or the
-- next step's and its zone is not one the route reaches only levels later. Levels: player 26, green range 7, so gray
-- below 19 (QuestieLib: gray when questLevel < level - range); full experience from 21 (Rules.Xp: the server's penalty
-- starts more than 5 levels below the player). Every expected value is worked by hand from those rules.
local ns = __addon_ns
local Port = ns.RoutePort

local LEVELS = { [1] = 18, [2] = 19, [3] = 24, [4] = 21, [5] = 20, [6] = 30, [7] = 15, [8] = 25, [9] = 16 }
local look = { greenRange = 7, level = function(q) return LEVELS[q] end }

local function context(extra)
  local c = { class = "DRUID", race = "Tauren", faction = "Horde", level = 26, game = "FOREVER", variant = "standard" }
  for k, v in pairs(extra or {}) do
    c[k] = v
  end
  return c
end

local function stateOf(inLog, complete, abandoned, done)
  inLog, complete, abandoned, done = inLog or {}, complete or {}, abandoned or {}, done or {}
  return {
    Done = function(_, q) return done[q] == true end,
    InLog = function(_, q) return inLog[q] == true end,
    Complete = function(_, q) return complete[q] == true end,
    Objective = function() return false end,
    Level = function() return 26 end,
    Xp = function() return 0, 1000 end,
    Gray = function(_, q) return LEVELS[q] ~= nil and LEVELS[q] < 19 end,
    Abandoned = function(_, q) return abandoned[q] == true end,
  }
end

local Steps = ns.RouteSteps
local step, accept, complete, turnin, ids = Steps.step, Steps.accept, Steps.complete, Steps.turnin, Steps.ids

describe("Fast route: the walk leaves gray quests and abandoned accepts", function()
  local CASES = {
    {
      "a gray accept is passed, a green one shown",
      { step("g18", { accept(1) }), step("g19", { accept(2) }) },
      {},
      { "g19" },
      { "g18=grey" },
    },
    {
      "an accept the player abandoned is passed",
      { step("left", { accept(3) }), step("next", { accept(8) }) },
      { nil, nil, { [3] = true } },
      { "next" },
      { "left=abandoned" },
    },
    {
      "an abandoned quest taken again is worked as any other",
      { step("take", { accept(3) }), step("kill", { complete(3) }), step("next", { accept(8) }) },
      { { [3] = true }, nil, { [3] = true } },
      { "kill", "next" },
      {},
    },
    {
      "a gray quest in the log not finished: its objectives and turn-in are passed",
      { step("kill", { complete(7) }), step("hand", { turnin(7) }), step("next", { accept(8) }) },
      { { [7] = true } },
      { "next" },
      { "kill=grey", "hand=grey" },
    },
    {
      "a gray quest in the log finished: its turn-in is shown",
      { step("kill", { complete(7) }), step("hand", { turnin(7) }), step("next", { accept(8) }) },
      { { [7] = true }, { [7] = true } },
      { "hand", "next" },
      {},
    },
    {
      "a quest of unknown level is never gray",
      { step("unknown", { accept(77) }), step("next", { accept(8) }) },
      {},
      { "unknown", "next" },
      {},
    },
    {
      "a step with a gray and a green accept is shown",
      { step("mixed", { accept(1), accept(3) }), step("next", { accept(8) }) },
      {},
      { "mixed", "next" },
      {},
    },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local a = case[3]
      local got = Port.Upcoming(case[2], context(), stateOf(a[1], a[2], a[3]), 3)
      expect(ids(got)).to_equal(case[4])
      local skipped = {}
      for i, s in ipairs(got[1].skipped) do
        skipped[i] = s.id .. "=" .. s.why
      end
      expect(skipped).to_equal(case[5])
    end)
  end

  it("gives the reason for a quest element left (Port.Element's second return)", function()
    local st = stateOf({ [7] = true }, nil, { [3] = true })
    expect({ Port.Element(accept(1), context(), st) }).to_equal({ nil, "grey" })
    expect({ Port.Element(accept(3), context(), st) }).to_equal({ nil, "abandoned" })
    expect({ Port.Element(complete(7), context(), st) }).to_equal({ nil, "grey" })
    expect(Port.Element(accept(2), context(), st)).to_equal("open")
  end)

  it(
    "hands in a gray quest in the log that has no objectives, finished though the game does not call it complete",
    function()
      local st = stateOf({ [9] = true })
      st.Objectives = function() return 0 end
      expect(Port.Element(turnin(9), context(), st)).to_equal("open")
    end
  )
end)

describe("Fast route: Realign", function()
  local CASES = {
    {
      "a full-experience quest in the log wins over an earlier new quest",
      { step("new", { accept(3) }), step("carry", { complete(4) }) },
      { { [4] = true } },
      "carry",
      "log",
    },
    {
      "a quest in the log below full experience (20, 6 under) does not; the earlier new quest is landed on",
      { step("new", { accept(3) }), step("carry", { complete(5) }) },
      { { [5] = true } },
      "new",
      "new",
    },
    {
      "a quest in the log at 21 (5 under) is full experience",
      { step("new", { accept(3) }), step("carry", { turnin(4) }) },
      { { [4] = true }, { [4] = true } },
      "carry",
      "log",
    },
    {
      "an abandoned accept is never landed on",
      { step("left", { accept(3) }), step("new", { accept(8) }) },
      { nil, nil, { [3] = true } },
      "new",
      "new",
    },
    {
      "a guide mostly gray ahead is passed (1 green of 3)",
      {
        step("a1", { accept(2) }, { guide = "A" }),
        step("a2", { accept(1) }, { guide = "A" }),
        step("a3", { accept(7) }, { guide = "A" }),
        step("b1", { accept(8) }, { guide = "B" }),
      },
      {},
      "b1",
      "new",
    },
    {
      "a guide gray for half its work ahead is not mostly gray",
      {
        step("a1", { accept(2) }, { guide = "A" }),
        step("a2", { accept(1) }, { guide = "A" }),
        step("b1", { accept(8) }, { guide = "B" }),
      },
      {},
      "a1",
      "new",
    },
    {
      "a quest in the log inside a guide mostly gray ahead is passed too",
      {
        step("a1", { complete(4) }, { guide = "A" }),
        step("a2", { accept(1) }, { guide = "A" }),
        step("a3", { accept(9) }, { guide = "A" }),
        step("b1", { accept(8) }, { guide = "B" }),
      },
      { { [4] = true } },
      "b1",
      "new",
    },
    {
      "a red quest still holds a step back (30 > 26 + 3)",
      { step("red", { accept(6), accept(8) }), step("new", { accept(3) }) },
      {},
      "new",
      "new",
    },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local a = case[3]
      local _, s, why = Port.Realign(case[2], context(), stateOf(a[1], a[2], a[3]), look)
      expect({ s and s.id, why }).to_equal({ case[4], case[5] })
    end)
  end
end)

describe("Fast route: a flight path stop only on the way", function()
  local function fm(map)
    return {
      id = 11899,
      name = "Shardi",
      town = "Brackenwall Village",
      location = "Brackenwall Village, Dustwallow Marsh",
      point = { uiMapId = map, x = 0.356, y = 0.319 },
      world = { x = 500, y = 20, inst = 1 },
    }
  end
  local LEVEL_OF = { [1441] = 26, [1413] = 12, [1445] = 35, [1444] = 29 }
  local function input(map, extra)
    local i = {
      stops = false,
      classQuests = "off",
      flightPaths = true,
      unlearned = { fm(map) },
      player = { x = 0, y = 0, inst = 1 },
      step = { x = 1000, y = 0, inst = 1 },
      named = {},
      trainers = {},
      quests = {},
      level = 26,
      maps = { [1441] = true, [1413] = true, [1444] = true },
      mapLevel = function(m) return LEVEL_OF[m] end,
      farFlights = {},
    }
    for k, v in pairs(extra or {}) do
      i[k] = v
    end
    return i
  end
  local CASES = {
    { "on the player's or the next step's map: offered", 1441, nil, "tauracle:fp:11899", nil },
    { "on neither map: left", 1445, nil, nil, "map" },
    { "a zone the route reaches 9 levels on: left", 1445, { maps = { [1445] = true } }, nil, "level" },
    { "a zone the route reaches at level + 3: offered", 1444, nil, "tauracle:fp:11899", nil },
    {
      "without the bounds (no maps, no levels): offered as before",
      1445,
      { maps = false, mapLevel = false },
      "tauracle:fp:11899",
      nil,
    },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local i = input(case[2], case[3])
      if i.maps == false then i.maps = nil end
      if i.mapLevel == false then i.mapLevel = nil end
      local s = Port.Priority(i)
      expect({ s and s.id, i.farFlights[1] and i.farFlights[1].why }).to_equal({ case[4], case[5] })
    end)
  end

  it("finds a zone's level as the lowest guide that sends the player there", function()
    local steps = {
      step("a", {}, { first = 12, point = { uiMapId = 1413 } }),
      step("b", {}, { first = 35, point = { uiMapId = 1445 } }),
      step("c", {}, { first = 22, point = { uiMapId = 1413 } }),
      step("d", {}, { first = 30 }),
    }
    expect(Port.MapLevels(steps)).to_equal({ [1413] = 12, [1445] = 35 })
  end)
end)
