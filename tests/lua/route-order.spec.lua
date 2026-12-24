-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

-- D43: the route walks the guides in order as RestedXP does. Expected values come from the decision's rules (status.md
-- D43) and RXPGuides' own behavior (a guide drops only by its #maxlevel, a step by its guards; the saved position
-- moves only through the steps it shows), each worked by hand for the small routes below.
local ns = __addon_ns
local Port = ns.RoutePort

local function context(level, extra)
  local c =
    { class = "DRUID", race = "Tauren", faction = "Horde", level = level, game = "FOREVER", variant = "standard" }
  for k, v in pairs(extra or {}) do
    c[k] = v
  end
  return c
end

local function stateOf(level, done, inLog, complete, known)
  done, inLog, complete, known = done or {}, inLog or {}, complete or {}, known or {}
  return {
    Done = function(_, q) return done[q] == true end,
    InLog = function(_, q) return inLog[q] == true end,
    Complete = function(_, q) return complete[q] == true end,
    Objective = function() return false end,
    Level = function() return level end,
    Xp = function() return 0, 1000 end,
    KnowsFlight = function(_, location) return known[location] == true end,
  }
end

local function step(id, elements, extra)
  local s = { id = id, elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end
local function accept(q) return { kind = "accept", questId = q } end
local function complete(q) return { kind = "complete", questId = q } end
local function turnin(q) return { kind = "turnin", questId = q } end
local function ids(items)
  local out = {}
  for i, item in ipairs(items) do
    out[i] = item.step.id
  end
  return out
end

describe("Route order: guides chain by their own #maxlevel, never by the range in their name", function()
  local function guides(maxlevel)
    return {
      {
        name = "10-20 First",
        variant = "standard",
        defaultfor = "Tauren",
        next = "20-23 Second",
        steps = { { elements = { accept(1) }, guards = {} } },
      },
      {
        name = "20-23 Second",
        variant = "standard",
        maxlevel = maxlevel,
        next = "23-30 Third",
        steps = { { elements = { accept(2) }, guards = {} } },
      },
      { name = "23-30 Third", variant = "standard", steps = { { elements = { accept(3) }, guards = {} } } },
    }
  end
  local CASES = {
    { "no #maxlevel, level below the ranges", nil, 15, { "10-20 First#1", "20-23 Second#1", "23-30 Third#1" } },
    {
      "no #maxlevel, level above every range but the last",
      nil,
      26,
      { "10-20 First#1", "20-23 Second#1", "23-30 Third#1" },
    },
    { "#maxlevel 22, level at it", 22, 22, { "10-20 First#1", "20-23 Second#1", "23-30 Third#1" } },
    {
      "#maxlevel 22, level above it: the guide drops, its next still follows",
      22,
      23,
      { "10-20 First#1", "23-30 Third#1" },
    },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local ctx = context(case[3])
      local steps = Port.Chain(guides(case[2]), ctx)
      local got = {}
      for i, s in ipairs(steps) do
        got[i] = s.id
      end
      expect(got).to_equal(case[4])
      expect(Port.Current(steps, ctx, stateOf(case[3])).id).to_equal("10-20 First#1")
    end)
  end
end)

describe("Route order: the walk from the mark", function()
  local level = 25
  local CASES = {
    {
      "an open first step holds the route although a later step is done",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }) },
      nil,
      { {}, { [2] = true } },
      { "a", "c" },
    },
    {
      "a later step done early is passed when reached, never jumped to",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }) },
      nil,
      { {}, { [1] = true, [2] = true } },
      { "c" },
    },
    {
      "a step whose .maxlevel guard the player is past is passed",
      { step("a", { accept(1) }, { guards = { { kind = "maxlevel", level = 24 } } }), step("b", { accept(2) }) },
      nil,
      { {} },
      { "b" },
    },
    {
      "a step whose .maxlevel guard still holds is shown",
      { step("a", { accept(1) }, { guards = { { kind = "maxlevel", level = 25 } } }), step("b", { accept(2) }) },
      nil,
      { {} },
      { "a", "b" },
    },
    {
      "an .xp step at the player's level is done; one above stays open",
      { step("a", { { kind = "xp", level = 25 } }), step("b", { { kind = "xp", level = 26 } }) },
      nil,
      { {} },
      { "b" },
    },
    {
      "a step of a guide whose range the player has passed is not dropped",
      { step("old", { accept(1) }, { top = 20 }), step("now", { accept(2) }, { top = 30 }) },
      nil,
      { {} },
      { "old", "now" },
    },
    {
      "a step for another class is passed",
      { step("a", { accept(1) }, { filter = "Warrior" }), step("b", { accept(2) }) },
      nil,
      { {} },
      { "b" },
    },
    {
      "a flight path learned early marks its own step done and skips no open step before it",
      { step("a", { accept(1) }), step("fp", { { kind = "fp", location = "Sun Rock" } }), step("c", { accept(3) }) },
      nil,
      { {}, {}, {}, { ["Sun Rock"] = true } },
      { "a", "c" },
    },
    {
      "the saved mark holds: open steps behind it never come back",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }) },
      { mark = { id = "b" } },
      { {} },
      { "b", "c" },
    },
    {
      "the saved mark's step done: the walk moves on from it",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }) },
      { mark = { id = "b" } },
      { { [2] = true } },
      { "c" },
    },
    {
      "migration (nothing saved): the route starts where the old mark stood, after the last done element",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }), step("d", { accept(4) }) },
      { mark = {} },
      { {}, { [3] = true } },
      { "d" },
    },
    {
      "a saved step the route no longer has: starts where the old mark stands",
      { step("a", { accept(1) }), step("b", { accept(2) }), step("c", { accept(3) }) },
      { mark = { id = "gone" } },
      { { [2] = true } },
      { "c" },
    },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local args = case[4]
      local st = stateOf(level, args[1], args[2], args[3], args[4])
      expect(ids(Port.Upcoming(case[2], context(level, case[3]), st, 3))).to_equal(case[5])
    end)
  end

  it("says which accepts it passed since the step shown before (mark.from), not only since the mark", function()
    local steps = { step("shown", { accept(1) }), step("waits", { accept(2) }), step("next", { accept(3) }) }
    local st = stateOf(level, { [1] = true })
    st.Waits = function(_, q) return q == 2 and { needs = 9 } or nil end
    local first = Port.Upcoming(steps, context(level, { mark = { id = "next", from = "shown" } }), st, 1)[1]
    expect(first.step.id).to_equal("next")
    expect(#first.passed).to_equal(1)
    expect(first.passed[1].questId).to_equal(2)
  end)
end)

describe("Route order: a quest in the log is never left behind the mark", function()
  local steps = {
    step("take", { accept(5) }),
    step("kill", { complete(5) }),
    step("hand", { turnin(5) }),
    step("other", { complete(6) }),
    step("skipme", { turnin(7) }),
    step("now", { accept(8) }),
    step("later", { turnin(6) }),
  }
  local st = stateOf(25, {}, { [5] = true, [6] = true, [7] = true })
  local ctx = context(25, { mark = { id = "now" }, skipped = { ["7:t"] = true } })

  it("lists its steps behind the mark in order, not ones the steps ahead name or the player set aside", function()
    local behind = Port.Behind(steps, ctx, st, 6)
    expect(ids(behind)).to_equal({ "kill", "hand" })
    expect(behind[1].quests).to_equal({ 5 })
  end)
  it("never walks the route back to them", function() expect(Port.Current(steps, ctx, st).id).to_equal("now") end)
  it(
    "lists nothing once the quest is turned in",
    function() expect(Port.Behind(steps, ctx, stateOf(25, { [5] = true }, { [6] = true }), 6)).to_equal({}) end
  )
end)

describe("Route order: Realign puts the character where RestedXP would", function()
  local LEVELS = { [1] = 18, [2] = 19, [3] = 30, [4] = 29, [5] = 24, [6] = 24, [7] = 24, [8] = 15, [9] = 24 }
  local look = { greenRange = 7, level = function(q) return LEVELS[q] end }
  local CASES = {
    {
      "gray boundary: a level-18 quest is gray, a level-19 one is not",
      { step("q18", { accept(1) }), step("q19", { accept(2) }) },
      { {} },
      "q19",
    },
    {
      "red boundary: a level-30 quest is too high, a level-29 one is not",
      { step("q30", { accept(3) }), step("q29", { accept(4) }) },
      { {} },
      "q29",
    },
    {
      "a completed quest's step is passed",
      { step("done", { accept(5) }), step("open", { accept(6) }) },
      { { [5] = true } },
      "open",
    },
    {
      "a step for a full-experience quest in the log is landed on first: no pickup travel",
      { step("gray", { accept(8) }), step("carry", { complete(7) }), step("open", { accept(6) }) },
      { {}, { [7] = true } },
      "carry",
    },
    {
      "a gray quest in the log is passed",
      { step("carry", { complete(8) }), step("open", { accept(6) }) },
      { {}, { [8] = true } },
      "open",
    },
    {
      "a quest of unknown level is never landed on",
      { step("unknown", { accept(77) }), step("open", { accept(6) }) },
      { {} },
      "open",
    },
    {
      "a step for another class is passed",
      { step("warrior", { accept(5) }, { filter = "Warrior" }), step("open", { accept(6) }) },
      { {} },
      "open",
    },
    {
      "a step without a quest is passed",
      {
        step("fp", { { kind = "fp", location = "Sun Rock" } }),
        step("xp", { { kind = "xp", level = 27 } }),
        step("open", { accept(6) }),
      },
      { {} },
      "open",
    },
    {
      "a step with one quest too high is passed though another fits",
      { step("mixed", { accept(5), accept(3) }), step("open", { accept(6) }) },
      { {} },
      "open",
    },
    {
      "a step with one gray and one fitting quest is landed on",
      { step("mixed", { accept(1), accept(9) }), step("open", { accept(6) }) },
      { {} },
      "mixed",
    },
    { "no step qualifies", { step("q18", { accept(1) }), step("q30", { accept(3) }) }, { {} }, nil },
  }
  for _, case in ipairs(CASES) do
    it(case[1], function()
      local args = case[3]
      local _, s = Port.Realign(case[2], context(26), stateOf(26, args[1], args[2]), look)
      expect(s and s.id).to_equal(case[4])
    end)
  end

  it("follows the level through the guide bands", function()
    local guides = {
      {
        name = "10-20 Low",
        variant = "standard",
        defaultfor = "Tauren",
        next = "20-30 High",
        steps = { { elements = { accept(8) }, guards = {} } },
      },
      { name = "20-30 High", variant = "standard", steps = { { elements = { accept(9) }, guards = {} } } },
    }
    local at16 = Port.Chain(guides, context(16))
    expect(select(2, Port.Realign(at16, context(16), stateOf(16), look)).id).to_equal("10-20 Low#1")
    local at26 = Port.Chain(guides, context(26))
    expect(select(2, Port.Realign(at26, context(26), stateOf(26), look)).id).to_equal("20-30 High#1")
  end)
end)
