-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua

local ns = __addon_ns
local Port = ns.RoutePort

local function context(level)
  return { class = "DRUID", race = "Tauren", faction = "Horde", level = level, game = "FOREVER", variant = "standard" }
end

local function stateOf(level, inLog, complete)
  return {
    Done = function() return false end,
    InLog = function(_, q) return inLog[q] == true end,
    Complete = function(_, q) return (complete or {})[q] == true end,
    Objective = function() return false end,
    Level = function() return level end,
    Xp = function() return 0, 36000 end,
  }
end

local function step(id, guide, elements)
  return { id = id, guide = guide, elements = elements, guards = {}, warnings = {} }
end
local function accept(q) return { kind = "accept", questId = q, text = "Accept " .. q } end
local function complete(q) return { kind = "complete", questId = q } end

describe("Realign never moves the mark back", function()
  local steps = {
    step("a#1", "a", { complete(1) }),
    step("a#2", "a", { complete(2) }),
    step("a#3", "a", { accept(3) }),
    step("b#1", "b", { accept(6) }),
    step("b#2", "b", { complete(4) }),
    step("b#3", "b", { complete(5) }),
  }
  local st = stateOf(28, { [1] = true, [2] = true, [4] = true, [5] = true })
  local levels = function() return 28 end
  local low = function(q) return q >= 4 and 10 or 28 end
  local function positions(aside)
    local out = {}
    for i, a in ipairs(aside or {}) do
      out[i] = a.position
    end
    return out
  end
  local cases = {
    {
      "the best target is behind: the mark goes forward, the quest behind is a side stop",
      { [1] = 6000, [2] = 10, [4] = 600, [5] = 600, [6] = 600 },
      { ["a#1"] = 0, ["a#2"] = 0, ["b#1"] = 600, ["b#2"] = 600, ["b#3"] = 600 },
      0,
      5,
      { 1 },
    },
    {
      "a quest behind far off (no point: 900 s) does not beat the route ahead: no side stop",
      { [1] = 2000, [2] = 2000, [4] = 1800, [5] = 600, [6] = 600 },
      { ["a#2"] = 3000, ["b#1"] = 60, ["b#2"] = 60, ["b#3"] = 60 },
      0,
      5,
      {},
    },
    {
      "a quest behind worth less than the least is no side stop, however near",
      { [1] = 300, [2] = 300, [4] = 600, [5] = 600, [6] = 600 },
      { ["a#1"] = 0, ["a#2"] = 0, ["b#2"] = 600, ["b#3"] = 600 },
      1000,
      5,
      {},
    },
    {
      "nothing ahead qualifies (4, 5, 6 gray at level 10): the mark stays (nil) and the side stops come nearest first, unmeasured last",
      { [1] = 3000, [2] = 3000 },
      { ["a#2"] = 120 },
      0,
      nil,
      { 2, 1 },
      low,
    },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local xp, seconds = case[2], case[3]
      local look = {
        greenRange = 5,
        level = case[7] or levels,
        xp = function(q) return xp[q] or 0 end,
        from = 4,
        least = case[4],
        seconds = function(s) return seconds[s.id] end,
      }
      local at, _, _, aside = Port.Realign(steps, context(28), st, look)
      expect({ at or "none", positions(aside) }).to_equal({ case[5] or "none", case[6] })
      if at then expect(at >= 4).to_equal(true) end
    end)
  end

  it("without experience data it still never lands before the mark", function()
    local at = Port.Realign(steps, context(28), st, { greenRange = 5, level = levels, from = 4 })
    expect(at).to_equal(5)
  end)
end)

describe("One worth-it rule for side stops (Port.Worth)", function()
  local cases = {
    {
      "a quick gray quest beside the player is worth it: xp per minute decides, not the color",
      { gray = true, perMinute = 400 },
      100,
      true,
    },
    { "a gray quest far off is not", { gray = true, perMinute = 20 }, 100, false },
    { "safe never offers a risky quest", { perMinute = 9999, risky = true }, 100, false, "safe" },
    { "fast allows a risky quest that pays", { perMinute = 9999, risky = true }, 100, true, "fast" },
    { "complete keeps whatever it pays", { perMinute = 1 }, 100, true, "complete" },
    { "beats the bar", { perMinute = 301 }, 300, true },
    { "equal to the bar is not worth the trip", { perMinute = 300 }, 300, false },
    { "a cross-zone flight that drags the rate under the bar", { perMinute = 95 }, 280, false },
    { "cannot be reached or pays nothing (0)", { perMinute = 0 }, 0, false },
    { "no bar known: the detour rule alone decides", { perMinute = 0 }, nil, true },
  }
  for _, case in ipairs(cases) do
    it(case[1], function() expect(Port.Worth(case[2], case[3], case[5])).to_equal(case[4]) end)
  end

  it("Priority offers an objective on the walk only when it is worth it", function()
    local player, next = { x = 0, y = 0, inst = 1 }, { x = 1000, y = 0, inst = 1 }
    local function work(extra)
      local w = {
        questId = 868,
        questName = "Egg Hunt",
        world = { x = 500, y = 0, inst = 1 },
        point = { uiMapId = 1413, x = 0.5, y = 0.5 },
        why = "nearby",
      }
      for k, v in pairs(extra) do
        w[k] = v
      end
      return w
    end
    local function offered(w, bar)
      local s = Port.Priority({ player = player, step = next, work = { w }, bar = bar })
      return s and s.id or "none"
    end
    expect(offered(work({ gray = true, perMinute = 20 }), 100)).to_equal("none")
    expect(offered(work({ gray = true, perMinute = 500 }), 100)).to_equal("tauracle:work:868")
    expect(offered(work({ perMinute = 90 }), 280)).to_equal("none")
    expect(offered(work({ perMinute = 400 }), 280)).to_equal("tauracle:work:868")
  end)
end)

describe("Realign's side stop", function()
  local cases = {
    {
      "the nearest by travel",
      {
        { questId = 9, questName = "Far", kind = "complete", seconds = 300 },
        { questId = 7, questName = "Near", kind = "complete", seconds = 60 },
      },
      "tauracle:aside:7",
      "Finish Near (in your log; the route waits for you)",
    },
    {
      "a measured one before an unmeasured one",
      {
        { questId = 1, questName = "Unknown", kind = "complete" },
        { questId = 2, questName = "Known", kind = "turnin", seconds = 900 },
      },
      "tauracle:aside:2",
      "Turn in Known (in your log; the route waits for you)",
    },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local s = Port.SideStop(case[2])
      expect({ s.id, s.reason, s.label }).to_equal({ case[3], case[4], "On the way" })
    end)
  end

  it("none without items", function() expect(Port.SideStop({})).to_be_nil() end)
end)

describe("Meanwhile stays near the absent giver", function()
  local function item(id) return { step = { id = id } } end
  local zones, seconds
  local look =
    { here = 1440, zone = function(s) return zones[s.id] end, seconds = function(s) return seconds[s.id] end }
  local cases = {
    { "the next step near the giver in the giver's zone", { n1 = 1440 }, { n1 = 30 }, "n1" },
    {
      "2096 yd off in the giver's zone (299 s at 7 yd/s) is too far; a nearer later one is shown",
      { n1 = 1440, n2 = 1440 },
      { n1 = 299, n2 = 60 },
      "n2",
    },
    { "another zone is never meanwhile, however near", { n1 = 1441 }, { n1 = 10 }, nil },
    { "a step with no place cannot be measured", { n1 = 1440 }, {}, nil },
    { "exactly the bound is near enough", { n1 = 1440 }, { n1 = 90 }, "n1" },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      zones, seconds = case[2], case[3]
      local got = Port.MeanwhileStep({ item("n1"), item("n2") }, look)
      expect(got and got.step.id or "none").to_equal(case[4] or "none")
    end)
  end
end)

describe("A prerequisite is named once, in plain words (Port.Before)", function()
  local cases = {
    { "another quest is named", "Betrayal from Within", "Blood Shards of Agamaggan", nil, "Blood Shards of Agamaggan" },
    {
      "another quest with a leading The keeps its own name",
      "Goblin Invaders",
      "The Sacred Flame",
      nil,
      "The Sacred Flame",
    },
    { "the chain's earlier part of the same name", "The Sacred Flame", "The Sacred Flame", nil, "its earlier part" },
    { "the same name without a leading The", "Call of Water", "Call of Water", nil, "its earlier part" },
    { "a quest of the same name that closes it", "The Sacred Flame", "The Sacred Flame", "took", "its other version" },
    { "the part before the one it waits on", "The Sacred Flame", "The Sacred Flame", "deeper", "the part before that" },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local said = Port.Before(case[2], case[3], case[4])
      expect(said).to_equal(case[5])
      expect(string.find(case[2] .. " needs " .. said .. " first", "the The", 1, true)).to_be_nil()
    end)
  end
end)
