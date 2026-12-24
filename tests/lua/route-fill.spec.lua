-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: addon/Tauracle/Features/Survival/Holds.lua
-- loads: addon/Tauracle/Features/Route/Fill.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local Fill, Port, RouteLine = ns.RouteFill, ns.RoutePort, ns.RouteLine
local DOT = " \194\183 "
local knownSpell
ns.ClientApi.PlayerClass = function() return "DRUID" end
ns.ClientApi.KnownSpell = function(id) return id == knownSpell end
TauracleCharacter = nil

describe("Mob experience the client paid (chat log, solo kills, half of each rested one)", function()
  local PAID = {
    { 28, 29, 194 },
    { 28, 28, 185 },
    { 28, 27, 164 },
    { 28, 26, 143 },
    { 28, 25, 124 },
    { 28, 24, 105 },
    { 28, 23, 87 },
    { 26, 28, 192 },
    { 26, 27, 184 },
    { 26, 26, 175 },
    { 25, 24, 150 },
    { 25, 23, 131 },
    { 24, 26, 182 },
    { 24, 25, 173 },
    { 24, 23, 145 },
    { 24, 22, 127 },
    { 24, 21, 109 },
  }
  for _, p in ipairs(PAID) do
    it(
      string.format("a level %d mob at %d paid %d", p[2], p[1], p[3]),
      function() expect(Fill.MobXp(p[2], p[1])).to_equal(p[3]) end
    )
  end
end)

describe("Mob experience at the player's level (worked by hand)", function()
  local CASES = {
    { "an even normal mob at 28: 5 * 28 + 45", 28, 28, "normal", 185 },
    { "two above: +10%, 203.5 to the even number", 30, 28, "normal", 204 },
    { "seven above counts as four: +20%", 35, 28, "normal", 222 },
    { "two below at 28 (zero difference 11): 175 * 9 / 11", 26, 28, "normal", 143 },
    { "six below: 155 * 5 / 11", 22, 28, "normal", 70 },
    { "at the gray level (28 - 2 - 5 = 21) nothing", 21, 28, "normal", 0 },
    { "an elite pays double", 28, 28, "elite", 370 },
    { "two below at 10 (zero difference 7): 85 * 5 / 7", 8, 10, "normal", 61 },
    { "one over the gray level at 10 (gray 4): 70 * 2 / 7", 5, 10, "normal", 20 },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function() expect(Fill.MobXp(c[2], c[3], c[4])).to_equal(c[5]) end)
  end
end)

local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER", variant = "standard" }

local function stateAt(level, into, needed, extra)
  local s = {
    Done = function() return false end,
    InLog = function() return false end,
    Complete = function() return false end,
    Objective = function() return false end,
    Level = function() return level end,
    Xp = function() return into, needed end,
  }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end

describe("An authored grind step", function()
  local grind = { kind = "xp", level = 28, xp = 25000, text = "Grind to 25000+/33900xp" }
  local CASES = {
    { "at 28 with 11481 of 25000 in: 13519 to go", { grind }, 28, 11481, 41400, { 13519, "needs 25000 xp into 28" } },
    {
      "at 27, 1000 short of 28: that 1000 and 25000 more",
      { grind },
      27,
      39000,
      40000,
      { 26000, "needs 25000 xp into 28" },
    },
    { "the target reached is no grind", { grind }, 28, 25000, 41400, nil },
    { "a step that also asks for a quest is no grind", { grind, { kind = "accept", questId = 5 } }, 28, 0, 41400, nil },
    {
      "a level target: the rest of the level",
      { { kind = "xp", level = 29 } },
      28,
      40000,
      41400,
      { 1400, "needs level 29" },
    },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local g = Fill.Grind({ elements = c[2] }, ctx, stateAt(c[3], c[4], c[5]))
      expect(g and { g.toGo, g.need }).to_equal(c[6])
    end)
  end

  it("names the next level when the target is more than one above, as the experience past it is not known", function()
    local function reason(now)
      local g = Fill.Grind({ elements = { { kind = "xp", level = 30 } } }, ctx, stateAt(now, 31027, 41400))
      return Fill.Stop({ better = {}, best = { questId = 1, kind = "accept", name = "A" }, cover = 100 }, g).reason
    end
    expect(reason(28)).to_equal("needs level 30 (10373 to level 29); quests cover 100 xp")
    expect(reason(29)).to_equal("needs level 30 (10373 to go); quests cover 100 xp")
  end)
end)

local MOBS = {
  [100] = { minLevel = 28, maxLevel = 28, rank = "normal", react = { Horde = "hostile" } },
  [101] = { minLevel = 26, maxLevel = 26, rank = "normal", react = { Horde = "hostile" } },
  [102] = { minLevel = 28, maxLevel = 28, rank = "elite", react = { Horde = "hostile" } },
  [103] = { minLevel = 28, maxLevel = 28, rank = "normal", react = { Horde = "friendly" } },
  [104] = { minLevel = 20, maxLevel = 20, rank = "normal", react = { Horde = "hostile" } },
}
local function mob(id) return MOBS[id] end

describe("Kill seconds by mob level (Fill.KillSeconds)", function()
  local CASES = {
    { "an even mob: the full 30", 28, 28, 30 },
    { "a mob above: the full 30", 30, 28, 30 },
    { "19 at 28 (the Naga): 30 * (19/28)^2", 19, 28, 30 * (19 / 28) ^ 2 },
    { "far below: never under a quarter", 5, 28, 7.5 },
    { "unknown level: the full 30", nil, 28, 30 },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function() expect(Fill.KillSeconds(c[2], c[3], 30)).to_equal(c[4]) end)
  end
end)

describe("Grinding experience per minute near the player", function()
  it(
    "pays (185 + 185 + 143) xp over 30 + 30 + 30 * (26/28)^2 s, the hostile mobs a solo player kills for experience (the elite, the friendly and the gray one left out)",
    function()
      local spawns =
        { { npcId = 100 }, { npcId = 100 }, { npcId = 101 }, { npcId = 102 }, { npcId = 103 }, { npcId = 104 } }
      local rate, count = Fill.GrindRate(spawns, { level = 28, faction = "Horde", mob = mob, killSeconds = 30 })
      expect({ rate, count }).to_equal({ 358, 3 })
    end
  )
  it("doubles while the rested pool lasts: all of it, half of it, none", function()
    local function rate(rested) return math.floor(Fill.RestedRate(370, rested, 3700)) end
    expect({ rate(nil), rate(0), rate(5000), rate(1850) }).to_equal({ 370, 370, 740, 493 })
  end)
  it(
    "has no rate with no mob worth killing",
    function()
      expect(
        Fill.GrindRate(
          { { npcId = 102 }, { npcId = 104 } },
          { level = 28, faction = "Horde", mob = mob, killSeconds = 30 }
        )
      ).to_be_nil()
    end
  )
end)

local function at(x, y, map) return { uiMapId = map or 1, x = x, y = y } end
local QUESTS = {
  [1] = {
    name = "Quest One",
    starts = { at(0.07, 0) },
    ends = { at(0.07, 0) },
    objectives = { { kind = "creature", npcs = { 100 }, count = 4, points = { at(0.14, 0) } } },
  },
  [2] = { name = "Quest Two", starts = { at(0.9, 0.9) }, ends = { at(0.35, 0) }, objectives = {} },
  [3] = {
    name = "Quest Three",
    starts = { at(0.9, 0.9) },
    ends = { at(0, 0.28) },
    objectives = {
      { kind = "creature", npcs = { 100 }, points = { at(0.5, 0.5) } },
      { kind = "creature", npcs = { 101 }, points = { at(0, 0.21) } },
    },
  },
  [4] = { name = "Held", starts = { at(0.01, 0) }, ends = { at(0.01, 0) }, objectives = {} },
  [5] = { name = "Elsewhere", starts = { at(0.5, 0.5, 2) }, ends = { at(0.5, 0.5, 2) }, objectives = {} },
  [6] = { name = "Gray", starts = { at(0.01, 0) }, ends = { at(0.01, 0) }, objectives = {} },
  [7] = { name = "Not for you", starts = { at(0.01, 0) }, ends = { at(0.01, 0) }, objectives = {} },
  [9] = { name = "Out of band", starts = { at(0.01, 0) }, ends = { at(0.01, 0) }, objectives = {} },
}
local XP = { [1] = 1000, [2] = 800, [3] = 500, [4] = 5000, [5] = 5000, [6] = 5000, [7] = 5000, [9] = 5000 }

local function look(extra)
  local l = {
    quest = function(q) return QUESTS[q] end,
    xp = function(q) return XP[q] or 0 end,
    doable = function(q) return q ~= 7 end,
    held = function(q) return q == 4 end,
    world = function(p) return { x = p.x * 1000, y = p.y * 1000, inst = p.uiMapId } end,
    travel = function(a, b)
      if a.inst ~= b.inst then return nil end
      return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / 7
    end,
    progress = function(q)
      if q == 3 then return { { left = 0 }, { left = 3 } } end
      return {}
    end,
    mob = mob,
    zone = function(uiMapId) return "Zone " .. uiMapId end,
  }
  for k, v in pairs(extra or {}) do
    l[k] = v
  end
  return l
end

local function whereAt(extra)
  local where = { look = look(), player = { x = 0, y = 0, inst = 1 }, ctx = ctx, killSeconds = 30 }
  for k, v in pairs(extra or {}) do
    where[k] = v
  end
  return where
end

local function accept(q) return { elements = { { kind = "accept", questId = q } }, guards = {} } end
local GUIDES = {
  { from = 28, to = 29, uiMapId = 1, steps = { accept(1), accept(4), accept(5), accept(6), accept(7) } },
  { from = 40, to = 41, uiMapId = 1, steps = { accept(9) } },
}

local function input(o)
  local i = {
    guides = GUIDES,
    ctx = ctx,
    log = { 2, 3 },
    player = { x = 0, y = 0, inst = 1 },
    look = look(),
    killSeconds = 30,
    state = stateAt(28, 11481, 41400, {
      InLog = function(_, q) return q == 2 or q == 3 end,
      Complete = function(_, q) return q == 2 end,
      Gray = function(_, q) return q == 6 end,
    }),
  }
  for k, v in pairs(o or {}) do
    i[k] = v
  end
  return i
end

local function ranked(list)
  local out = {}
  for i, c in ipairs(list) do
    out[i] = { c.questId, c.kind, c.xp, math.floor(c.seconds + 0.5), math.floor(c.perMinute) }
  end
  return out
end

describe(
  "Quests that fill a grind step, by experience per minute (7 yd/s on foot, a minute at each giver, 30 s an even kill, less below the player)",
  function()
    local ALL = { { 2, "turnin", 800, 110, 436 }, { 1, "accept", 1740, 270, 386 }, { 3, "complete", 929, 178, 313 } }
    local CASES = {
      { "every reachable quest that beats grinding, best first", {}, 347, { ALL[1], ALL[2] }, 2, 2540 },
      { "no grinding estimate: every reachable quest", {}, nil, ALL, 2, 3469 },
      { "nothing beats grinding: no quest", {}, 500, {}, nil, 0 },
      {
        "a quest the player set aside is left out",
        {
          ctx = {
            class = "DRUID",
            race = "Tauren",
            faction = "Horde",
            level = 28,
            game = "FOREVER",
            variant = "standard",
            skipped = { ["2:t"] = true },
          },
        },
        347,
        { ALL[2] },
        1,
        1740,
      },
    }
    for _, c in ipairs(CASES) do
      it(c[1], function()
        local plan = Fill.Plan(input(c[2]), c[3])
        expect(ranked(plan.better)).to_equal(c[4])
        expect(plan.best and plan.best.questId).to_equal(c[5])
        expect(plan.cover).to_equal(c[6])
      end)
    end

    it("weighs no quest that only an item starts, unless it is in the log", function()
      local quest = { id = 1, name = "The Harvester", starts = { at(1, 0) }, ends = { at(2, 0) }, objectives = {} }
      local drop = {
        id = 1,
        name = "The Harvester",
        starts = { at(1, 0) },
        ends = { at(2, 0) },
        objectives = {},
        startItem = { id = 5138, name = "Harvester's Head" },
      }
      local where = whereAt()
      expect(Fill.Candidate(1, "accept", quest, where) ~= nil).to_equal(true)
      expect(Fill.Candidate(1, "accept", drop, where)).to_be_nil()
      expect(Fill.Candidate(1, "complete", drop, where) ~= nil).to_equal(true)
    end)

    it("weighs held, gray, other-continent, not-doable and out-of-band quests not at all", function()
      local seen = {}
      for _, c in ipairs(Fill.Plan(input(), nil).all) do
        seen[#seen + 1] = c.questId
      end
      table.sort(seen)
      expect(seen).to_equal({ 1, 2, 3 })
    end)
  end
)

local TWO_KILLS = {
  name = "Two Kills",
  starts = { at(0.007, 0) },
  ends = { at(0.007, 0) },
  objectives = { { kind = "creature", npcs = { 100 }, required = 2, points = { at(0.014, 0) } } },
}

describe("An accept priced on its objective's amount", function()
  it(
    "kills the 2 the store requires, not a guessed 8: 1 s, 60 at the giver, 1, 2 * 30 s, 1, 60 at the giver",
    function()
      local c = Fill.Candidate(1, "accept", TWO_KILLS, whereAt())
      expect({ c.seconds, c.xp }).to_equal({ 183, 1000 + 2 * 185 })
    end
  )
end)

describe("Quests against grinding while rested", function()
  it("a small pool, which grinding would use too, raises no quest above grinding and hides no turn-in", function()
    local function plan(rested) return Fill.Plan(input({ rested = rested, toGo = 20000 }), 360) end
    expect(#plan(0).better).to_equal(1)
    expect(plan(740).better[1].questId).to_equal(2)
    expect(#plan(740).better).to_equal(1)
    expect(plan(740).rate).to_equal(366)
  end)
  it("counts the pool once over the quests it lists", function()
    local fillPlan = Fill.Plan(input({ rested = 1480 }), nil)
    local fought, plain = 0, 0
    for _, c in ipairs(fillPlan.better) do
      fought, plain = fought + c.fought, plain + c.plain
    end
    expect(fillPlan.cover).to_equal(plain + fought + math.min(fought, 740))
  end)
end)

describe("A quest's kills while rested", function()
  local function xp(rested) return Fill.Candidate(1, "accept", TWO_KILLS, whereAt({ rested = rested })).xp end

  it(
    "pay twice up to the pool, the quest's own experience once",
    function() expect({ xp(0), xp(10000), xp(370) }).to_equal({ 1370, 1740, 1555 }) end
  )
end)

describe(
  "A quest item's work: 4 items, 30 s an even kill, 30 * (26/28)^2 s and 143 xp a kill two below at 28",
  function()
    local QUICK = 30 * (26 / 28) ^ 2
    local CASES = {
      {
        "the mob that drops it more often, listed last: 25% of 101, so 16 kills",
        { 104, 100, 101 },
        { [104] = 0, [100] = 10, [101] = 25 },
        { 16 * QUICK, 16 * 143 },
      },
      {
        "the mob that drops it more often, listed first",
        { 101, 100, 104 },
        { [104] = 0, [100] = 10, [101] = 25 },
        { 16 * QUICK, 16 * 143 },
      },
      { "no drop rate known: 2 kills an item of the first mob", { 100, 101 }, {}, { 8 * 30, 8 * 185 } },
    }
    for _, c in ipairs(CASES) do
      it(c[1], function()
        local rates = { dropRate = function(itemId, npcId) return itemId == 5051 and c[3][npcId] or nil end }
        local seconds, xp = Fill.Work(
          { kind = "item", id = 5051, npcs = c[2] },
          4,
          { look = look(rates), ctx = ctx, killSeconds = 30 }
        )
        expect({ seconds, xp }).to_equal(c[4])
      end)
    end
  end
)

describe("A quest object and the pull standing over it (map 1000 yards square, 30 s a kill)", function()
  local GUARDS = {
    [100] = { name = "Even", minLevel = 28, maxLevel = 28, rank = "normal", react = { Horde = "hostile" } },
    [103] = { name = "Friend", minLevel = 28, maxLevel = 28, rank = "normal", react = { Horde = "friendly" } },
    [105] = { name = "Three Up", minLevel = 31, maxLevel = 31, rank = "normal", react = { Horde = "hostile" } },
    [106] = { name = "Four Up", minLevel = 32, maxLevel = 32, rank = "normal", react = { Horde = "hostile" } },
    [107] = { name = "Two Up", minLevel = 30, maxLevel = 30, rank = "normal", react = { Horde = "hostile" } },
    [108] = { name = "Even Elite", minLevel = 28, maxLevel = 28, rank = "elite", react = { Horde = "hostile" } },
  }
  local function guarded(spawns)
    local source = {}
    function source:Near(_, x, y, dx, dy)
      local out = {}
      for _, s in ipairs(spawns) do
        if math.abs(s.x - x) <= dx and math.abs(s.y - y) <= dy then out[#out + 1] = s end
      end
      return out
    end
    function source:Mob(id) return GUARDS[id] end
    return whereAt({ look = look({ source = source, size = function() return 1000, 1000 end }) })
  end
  local function by(npcId, yards) return { npcId = npcId, x = 0.5 + yards / 1000, y = 0.5 } end
  local box = { kind = "object", points = { at(0.5, 0.5) } }

  local CASES = {
    { "nothing hostile in reach: 20 s a pickup", { by(103, 3), by(100, 25) }, { 40, 0 } },
    { "one even guard (score 1): 20 s and a 30 s kill worth 185 xp a pickup", { by(100, 3) }, { 100, 370 } },
    {
      "one guard three up (score 1.2^6, just under 3): kept, 1.2^3 * 30 s and 185 * 1.15 = 213 xp a kill",
      { by(105, 3) },
      { 143.68, 426 },
    },
    { "one guard four up (score 1.2^8, over 3): left out", { by(106, 3) }, nil },
    { "three even guards (score 1 + 2 + 3 = 6, over 3): left out", { by(100, 3), by(100, 6), by(100, 9) }, nil },
  }
  local function rounded(seconds, xp) return seconds and { math.floor(seconds * 1000 + 0.5) / 1000, xp } end
  for _, c in ipairs(CASES) do
    it(c[1] .. " (safe goal)", function()
      ns.Plan:SetGoal("safe")
      expect(rounded(Fill.Work(box, 2, guarded(c[2])))).to_equal(c[3])
    end)
  end

  local BEAR_FORM = 5487
  local FAST = {
    {
      "one guard four up (1.2^8 = 4.3, under 3 * 1.5): kept, 1.2^4 * 30 s and 222 xp a kill",
      { by(106, 3) },
      nil,
      { 164.416, 444 },
    },
    {
      "an even elite (score 4.5): kept, three times the health so 90 s, and 370 xp a kill",
      { by(108, 3) },
      nil,
      { 220, 740 },
    },
    {
      "a guard two up and an even one (1 + 1.44 * 2.44 = 4.51, just over 4.5): left out",
      { by(107, 3), by(100, 5) },
      nil,
      nil,
    },
    {
      "the same pull for a druid who knows Bear Form (limit 4.5 * 1.2 = 5.4): kept",
      { by(107, 3), by(100, 5) },
      BEAR_FORM,
      { 186.4, 778 },
    },
    {
      "three even guards (score 6): left out in Bear Form too",
      { by(100, 3), by(100, 6), by(100, 9) },
      BEAR_FORM,
      nil,
    },
  }
  for _, c in ipairs(FAST) do
    it("takes the limit the threat hold takes: " .. c[1] .. " (fast goal)", function()
      ns.Plan:SetGoal("fast")
      knownSpell = c[3]
      local got = rounded(Fill.Work(box, 2, guarded(c[2])))
      knownSpell = nil
      expect(got).to_equal(c[4])
    end)
  end

  local chest = { name = "Guarded Box", starts = { at(0.007, 0) }, ends = { at(0.007, 0) }, objectives = { box } }

  it("pays no better than grinding even mobs (185 xp in 30 s) when an elite stands guard", function()
    ns.Plan:SetGoal("fast")
    local seconds, xp = Fill.Work(box, 1, guarded({ by(108, 3) }))
    expect(xp / seconds < 185 / 30).to_equal(true)
  end)

  it("leaves a quest whose object is held out of the plan", function()
    ns.Plan:SetGoal("safe")
    expect(Fill.Candidate(1, "accept", chest, guarded({ by(106, 3) }))).to_be_nil()
  end)

  it("a quest with a hard guard carries its warning to the stop; one with an even guard carries none", function()
    ns.Plan:SetGoal("fast")
    local function stop(spawns)
      local c = Fill.Candidate(2, "accept", chest, guarded(spawns))
      return Fill.Stop({ best = c, better = { c }, cover = c.xp }, { need = "needs 500 xp into 28", toGo = 500 })
    end
    expect(stop({ by(106, 3) }).warnings).to_equal({ "Four Up is level 32 (+4): start it at full health." })
    expect(stop({ by(100, 3) }).warnings).to_equal({})
  end)
end)

describe("The step frame on a filled grind step", function()
  local grind = { level = 28, xp = 25000, toGo = 13519, need = "needs 25000 xp into 28" }
  local function frame(rate)
    local plan = Fill.Plan(input(), rate)
    local stop = Fill.Stop(plan, grind)
    local m = RouteLine.Describe(stop, { text = stop.reason }, {
      status = function(e) return Port.Element(e, ctx, input().state) end,
      xp = function() return nil end,
      name = function(q) return QUESTS[q] and QUESTS[q].name end,
      waits = function() return nil end,
      inLog = function() return true end,
      objectives = function() return 0 end,
      progress = function() return nil end,
    })
    return stop, m
  end

  it(
    "shows the best quest instead of grinding, its experience and zone, with the grind target as the reason",
    function()
      local stop, m = frame(347)
      expect(stop.id).to_equal("tauracle:fill:2")
      expect(RouteLine.Headline(m)).to_equal("Instead of grinding: Quest Two" .. DOT .. "800 xp" .. DOT .. "Zone 1")
      expect(m.reason).to_equal("needs 25000 xp into 28 (13519 to go); quests cover 2540 xp")
    end
  )

  it("lists the quests that beat grinding and the grinding estimate in the hover", function()
    local _, m = frame(347)
    expect(m.why).to_equal({
      "needs 25000 xp into 28 (13519 to go); quests cover 2540 xp",
      "1. Quest Two: 800 xp, 436 xp/min (Zone 1)",
      "2. Quest One: 1740 xp, 386 xp/min (Zone 1)",
      "Grinding here: about 347 xp/min",
    })
  end)

  it(
    "is no stop when no quest beats grinding",
    function() expect(Fill.Stop(Fill.Plan(input(), 500), grind)).to_be_nil() end
  )

  local function campOf(mobs, rows, level, rested)
    local spawns = {}
    for id, row in ipairs(rows) do
      for i = 1, row.n do
        spawns[#spawns + 1] = { npcId = id, x = row.x + i / 10000, y = row.y }
      end
      mobs[id].react = mobs[id].react or { Horde = "hostile" }
      mobs[id].rank = mobs[id].rank or "normal"
    end
    return Fill.GrindCamp({
      source = { Near = function() return spawns end, Mob = function(_, id) return mobs[id] end },
      size = function() return 4000, 3000 end,
      uiMapId = 1,
      x = 0.2,
      y = 0.3,
      level = level,
      faction = "Horde",
      killSeconds = 30,
      toGo = 50000,
      rested = rested,
      risky = function() return false end,
    })
  end

  it("halves a camp's grind minutes over the rested pool, as the trip between camps does", function()
    local function pick(rested)
      local mobs = { { name = "Near", minLevel = 28, maxLevel = 28 }, { name = "Far", minLevel = 30, maxLevel = 30 } }
      return campOf(mobs, { { n = 40, x = 0.2, y = 0.31 }, { n = 40, x = 0.95, y = 0.95 } }, 30, rested).name
    end
    expect({ pick(nil), pick(1000000) }).to_equal({ "Far", "Near" })
  end)

  it("grinds on neither elites, the other side's people nor the mobs beside them", function()
    local camp = campOf({
      { name = "Elite", minLevel = 25, maxLevel = 25, rank = "elite" },
      { name = "Guard", minLevel = 29, maxLevel = 29, react = { Horde = "hostile", Alliance = "friendly" } },
      { name = "Beside", minLevel = 29, maxLevel = 29 },
      { name = "Beast", minLevel = 27, maxLevel = 27 },
      { name = "By the elite", minLevel = 29, maxLevel = 29 },
    }, {
      { n = 40, x = 0.2, y = 0.2 },
      { n = 40, x = 0.4, y = 0.2 },
      { n = 40, x = 0.4, y = 0.2 },
      { n = 20, x = 0.8, y = 0.8 },
      { n = 40, x = 0.2, y = 0.2 },
    }, 30)
    expect(camp.name).to_equal("Beast")
  end)

  it("names both mobs of a mixed camp, their levels, and leads to one of the first", function()
    local camp = campOf({
      { name = "Bear", minLevel = 25, maxLevel = 26 },
      { name = "Strider", minLevel = 30, maxLevel = 31 },
      { name = "Wolf", minLevel = 28, maxLevel = 28 },
    }, { { n = 10, x = 0.21, y = 0.2 }, { n = 9, x = 0.22, y = 0.2 }, { n = 8, x = 0.215, y = 0.2 } }, 30)
    expect({ camp.name, camp.min, camp.max, camp.point.x < 0.212 }).to_equal({ "Bear and Strider", 25, 31, true })
  end)

  it(
    "names a rare that stands beside the camp, but neither a gray one, one far off nor one of no known level",
    function()
      local camp = campOf({
        { name = "Coastrunner", minLevel = 30, maxLevel = 31 },
        { name = "Scargil", minLevel = 30, maxLevel = 30, rank = "rare" },
        { name = "Gray Rare", minLevel = 20, maxLevel = 20, rank = "rare" },
        { name = "Far Rare", minLevel = 30, maxLevel = 30, rank = "rareelite" },
        { name = "Unknown Rare", minLevel = 9999, maxLevel = 9999, rank = "rare" },
      }, {
        { n = 10, x = 0.2, y = 0.2 },
        { n = 1, x = 0.205, y = 0.2 },
        { n = 1, x = 0.2, y = 0.21 },
        { n = 1, x = 0.8, y = 0.8 },
        { n = 1, x = 0.23, y = 0.2 },
      }, 30)
      expect({ camp.name, camp.rares }).to_equal({ "Coastrunner", { { name = "Scargil", level = 30, rank = "rare" } } })
    end
  )

  it("lists the rares beside the camp nearest first", function()
    local camp = campOf({
      { name = "Coastrunner", minLevel = 30, maxLevel = 31 },
      { name = "Alpha", minLevel = 30, maxLevel = 30, rank = "rare" },
      { name = "Zed", minLevel = 30, maxLevel = 30, rank = "rare" },
    }, { { n = 10, x = 0.2, y = 0.2 }, { n = 1, x = 0.23, y = 0.2 }, { n = 1, x = 0.205, y = 0.2 } }, 30)
    local names = {}
    for i, r in ipairs(camp.rares) do
      names[i] = r.name
    end
    expect(names).to_equal({ "Zed", "Alpha" })
  end)

  it("takes a mob by its highest level", function()
    local camp = campOf(
      { { name = "Wide", minLevel = 36, maxLevel = 37 }, { name = "Even", minLevel = 33, maxLevel = 33 } },
      { { n = 40, x = 0.2, y = 0.3 }, { n = 10, x = 0.8, y = 0.8 } },
      33
    )
    expect(camp.name).to_equal("Even")
  end)

  it("grinds on mobs near the player's level before mobs three levels higher that pay a little more each", function()
    local camp = campOf(
      { { name = "Even", minLevel = 33, maxLevel = 33 }, { name = "Higher", minLevel = 36, maxLevel = 36 } },
      { { n = 40, x = 0.2, y = 0.2 }, { n = 40, x = 0.2, y = 0.4 } },
      33
    )
    expect(camp.name).to_equal("Even")
  end)
end)
