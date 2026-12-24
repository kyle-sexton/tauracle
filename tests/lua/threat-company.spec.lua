-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: tests/lua/support/Threat.lua

local ns = __addon_ns
local T, TestThreat = ns.Threat, ns.TestThreat
local P, HOSTILE, MOBS, source = TestThreat.P, TestThreat.HOSTILE, TestThreat.MOBS, TestThreat.source
local place, input, questCtx, names = TestThreat.place, TestThreat.input, TestThreat.questCtx, TestThreat.names

describe("Who stands in the pull: no fight with a friend, no rare in waiting, one creature per spawn point", function()
  MOBS[20] = {
    id = 20,
    name = "Elder Windshaper",
    minLevel = 20,
    maxLevel = 20,
    rank = "normal",
    family = "Humanoid",
    react = { Horde = "friendly", Alliance = "hostile" },
  }
  MOBS[21] =
    { id = 21, name = "Stormherald", minLevel = 30, maxLevel = 30, rank = "rare", family = "Humanoid", react = HOSTILE }
  MOBS[22] = {
    id = 22,
    name = "Razorsnout",
    minLevel = 30,
    maxLevel = 30,
    rank = "rareelite",
    family = "Humanoid",
    react = HOSTILE,
  }
  MOBS[23] =
    { id = 23, name = "Drudger", minLevel = 26, maxLevel = 26, rank = "normal", family = "Humanoid", react = HOSTILE }
  MOBS[24] =
    { id = 24, name = "Foreman", minLevel = 29, maxLevel = 29, rank = "normal", family = "Humanoid", react = HOSTILE }

  it("a kill-credit target friendly to the player is no pull, hostile to the other faction it is", function()
    local i = input({ { 20, 0.5, 0.5 } }, 9)
    i.target = 20
    local other = input({ { 20, 0.5, 0.5 } }, 9, "Alliance")
    other.target = 20
    expect({ T.Pull(i) == nil, T.Pull(other).target.name }).to_equal({ true, "Elder Windshaper" })
  end)

  it("a rare or rare elite add is not counted; a rare target still is", function()
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 21, 0.51, 0.5 }, { 22, 0.5, 0.51 } }, 28)))).to_equal({})
    local i = input({ { 21, 0.5, 0.5 } }, 28)
    i.target = 21
    expect(T.Pull(i).target.rank).to_equal("rare")
  end)

  it(
    "a boss, or a mob whose level no source knows, listed at several points is no add beside a kill target; at its one point it is",
    function()
      MOBS[25] =
        { id = 25, name = "Thane", minLevel = 63, maxLevel = 63, rank = "boss", family = "Undead", react = HOSTILE }
      MOBS[26] = {
        id = 26,
        name = "Nightmare",
        minLevel = 9999,
        maxLevel = 9999,
        rank = "elite",
        family = "Turtle",
        react = HOSTILE,
      }
      local function pull(points)
        local spawns = { { 1, 0.5, 0.5 }, { 25, 0.51, 0.5 }, { 26, 0.5, 0.51 } }
        local i = input(spawns, 28)
        function i.source:Spawns(id)
          local out = {}
          for n = 1, id == 1 and 1 or points do
            out[n] = P(0.5, 0.5)
          end
          return out
        end
        return names(T.Pull(i))
      end
      expect({ pull(2), pull(1) }).to_equal({ {}, { "Nightmare", "Thane" } })
    end
  )

  it(
    "a mob listed on the target's own spawn point is that slot's other occupant, not an add",
    function() expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 23, 0.5, 0.5 } }, 28)))).to_equal({}) end
  )

  it("a unique target's other spawn points are its own slots too", function()
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 1, 0.51, 0.5 }, { 23, 0.51, 0.5 } }, 28)))).to_equal({})
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 1, 0.51, 0.5 }, { 23, 0.51, 0.5 } }, 28, "Horde", false)))).to_equal({
      "Steelsnap",
    })
  end)

  it(
    "two mobs listed on one spawn point are one add, the stronger",
    function()
      expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 23, 0.51, 0.5 }, { 24, 0.51, 0.5 } }, 28)))).to_equal({ "Foreman" })
    end
  )

  it("an objective any of several mobs fills is judged at the easiest one's typical spot", function()
    local spawns = {
      { 1, 0.2, 0.2 },
      { 2, 0.205, 0.2 },
      { 2, 0.2, 0.205 },
      { 1, 0.5, 0.5 },
      { 2, 0.505, 0.5 },
      { 2, 0.5, 0.505 },
      { 3, 0.7, 0.7 },
    }
    local q = T.Quest({
      {
        npcs = { 1, 3 },
        need = 8,
        mobs = { { points = { P(0.2, 0.2), P(0.5, 0.5) } }, { points = { P(0.7, 0.7) } } },
      },
    }, questCtx(28, spawns))
    expect({ q.pull.target.name, q.held }).to_equal({ "Galak Mauler", false })
  end)

  describe("a drop is judged on the easiest mobs that together yield it, drop rate times how many stand", function()
    local CAMP = {
      { 1, 0.2, 0.2 },
      { 2, 0.205, 0.2 },
      { 2, 0.2, 0.205 },
      { 1, 0.5, 0.5 },
      { 2, 0.505, 0.5 },
      { 2, 0.5, 0.505 },
      { 3, 0.7, 0.7 },
      { 3, 0.8, 0.8 },
    }
    local POINTS = { { points = { P(0.2, 0.2), P(0.5, 0.5) } }, { points = { P(0.7, 0.7), P(0.8, 0.8) } } }
    local CASES = {
      { "the camp drops it 5 times as often", { 5, 1 }, "Steelsnap" },
      { "the loner drops it 5 times as often", { 1, 5 }, "Galak Mauler" },
      { "both yield it alike: the easiest", { 5, 4 }, "Galak Mauler" },
      { "no source gives a rate: the easiest", nil, "Galak Mauler" },
      { "a dropper without a rate is not the one farmed", { 5 }, "Steelsnap" },
    }
    for _, c in ipairs(CASES) do
      it(c[1], function()
        local q = T.Quest({ { npcs = { 1, 3 }, need = 1, mobs = POINTS, rates = c[2] } }, questCtx(28, CAMP))
        expect(q.pull.target.name).to_equal(c[3])
      end)
    end
  end)

  it("several light droppers stand in for the best one, and the hardest of them is the pull", function()
    local spawns, npcs, mobs = { { 1, 0.2, 0.2 }, { 1, 0.205, 0.2 }, { 1, 0.2, 0.205 } }, { 1, 3, 6 }, {}
    for i, at in ipairs({ { 0.2, 0.2 }, { 0.7, 0.7 }, { 0.9, 0.9 } }) do
      mobs[i] = { points = { P(at[1], at[2]) } }
      if i > 1 then spawns[#spawns + 1] = { npcs[i], at[1], at[2] } end
    end
    local q = T.Quest({ { npcs = npcs, need = 8, mobs = mobs, rates = { 10, 4, 4 } } }, questCtx(28, spawns))
    expect(q.pull.target.name).to_equal("Galak Mauler")
  end)

  it("a dropper far out of the player's reach sets no measure, however well it drops", function()
    MOBS[50] = {
      id = 50,
      name = "Town Skunk",
      minLevel = 60,
      maxLevel = 60,
      rank = "normal",
      family = "Beast",
      react = { Horde = "hostile" },
    }
    local at = function(x) return { points = { P(x, x) } } end
    local q = T.Quest(
      { { npcs = { 3, 50 }, need = 8, mobs = { at(0.2), at(0.8) }, rates = { 5, 100 } } },
      questCtx(28, { { 3, 0.2, 0.2 }, { 50, 0.8, 0.8 } })
    )
    MOBS[50] = nil
    expect(q.pull.target.name).to_equal("Galak Mauler")
  end)

  it("the measure is rate times how many stand, two thirds of the best", function()
    local function farmed(rates, stand)
      local npcs, mobs, spawns =
        { 3, 1 }, { { points = {} }, { points = {} } }, { { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 } }
      for i, n in ipairs(stand) do
        for _ = 1, n do
          mobs[i].points[#mobs[i].points + 1] = P(i == 1 and 0.1 or 0.5, i == 1 and 0.1 or 0.5)
        end
      end
      return T.Quest({ { npcs = npcs, need = 8, mobs = mobs, rates = rates } }, questCtx(28, spawns)).pull.target.name
    end
    expect(farmed({ 10, 5 }, { 1, 4 })).to_equal("Steelsnap")
    expect(farmed({ 8, 10 }, { 1, 1 })).to_equal("Galak Mauler")
  end)

  describe("a quest is judged near its arrow too", function()
    local POINTS = { P(0.1, 0.1), P(0.2, 0.1), P(0.3, 0.1), P(0.8, 0.8) }
    local PACK = { { 2, 0.805, 0.8 }, { 2, 0.8, 0.805 } }
    local function judged(arrows, points, spawns, level)
      return T.Quest({ { npcs = { 1 }, need = 8, points = points, arrows = arrows } }, questCtx(level or 28, spawns))
    end
    local function arrow(x, y) return { P(x, y) } end

    it("without an arrow the typical pull decides", function()
      local q = judged(nil, POINTS, PACK)
      expect({ q.held, #q.pull.adds }).to_equal({ false, 0 })
    end)
    it("a camp at the arrow holds an otherwise easy quest, and is the pull told", function()
      local q = judged(arrow(0.8, 0.79), POINTS, PACK)
      expect({ q.held, #q.pull.adds, q.spot.x }).to_equal({ true, 2, 0.8 })
    end)
    it("an easy arrow does not free a quest whose typical pull is over the limit", function()
      local points = { POINTS[1], POINTS[4], POINTS[4], POINTS[4] }
      local q = judged(arrow(0.1, 0.1), points, PACK)
      expect({ q.held, #q.pull.adds }).to_equal({ true, 2 })
    end)
    it("when neither is over the limit, the pull at the arrow is the one told", function()
      local q = judged(arrow(0.8, 0.79), POINTS, PACK, 33)
      expect({ q.held, #q.pull.adds }).to_equal({ false, 2 })
    end)
    it("an arrow none of its mobs stand near changes nothing", function()
      local q = judged(arrow(0.5, 0.9), POINTS, PACK)
      expect({ q.held, #q.pull.adds }).to_equal({ false, 0 })
    end)
    it("an objective with no mob near the arrow still speaks with its typical pull", function()
      local q = T.Quest({
        { npcs = { 1 }, need = 8, points = { POINTS[1] }, arrows = arrow(0.1, 0.1) },
        { npcs = { 1 }, need = 8, points = { POINTS[4] }, arrows = arrow(0.1, 0.1) },
      }, questCtx(33, PACK))
      expect({ q.held, #q.pull.adds }).to_equal({ false, 2 })
    end)
    it("droppers near the arrow are met together, each weighed by its drop rate", function()
      local mobs = { { points = { P(0.8, 0.8) } }, { points = { P(0.7, 0.8) } } }
      local function told(rates)
        return T.Quest(
          { { npcs = { 1, 3 }, need = 8, mobs = mobs, rates = rates, arrows = arrow(0.75, 0.8) } },
          questCtx(33, PACK)
        ).pull.target.name
      end
      expect({ told({ 10, 9 }), told({ 9, 10 }) }).to_equal({ "Steelsnap", "Galak Mauler" })
    end)
    it("an arrow within reach of a mob far out of the player's league holds the quest", function()
      MOBS[51] = {
        id = 51,
        name = "Town Guard",
        minLevel = 55,
        maxLevel = 55,
        rank = "normal",
        family = "Humanoid",
        react = { Horde = "hostile" },
      }
      local q = judged(arrow(0.1, 0.14), POINTS, { { 51, 0.1, 0.15 } }, 33)
      MOBS[51] = nil
      expect({ q.held, q.back == nil, q.pull.target.name }).to_equal({ true, true, "Town Guard" })
    end)
    it("a mob that only walks past the arrow, or whose level nobody knows, holds nothing there", function()
      local function held(level, spawns, patrols)
        MOBS[51] = {
          id = 51,
          name = "Passer-by",
          minLevel = level,
          maxLevel = level,
          rank = "normal",
          family = "Humanoid",
          react = { Horde = "hostile" },
        }
        local q = T.Quest(
          { { npcs = { 1 }, need = 8, mobs = { { points = POINTS } }, arrows = arrow(0.1, 0.14) } },
          questCtx(33, spawns, patrols)
        )
        MOBS[51] = nil
        return q.held
      end
      expect({
        held(55, { { 51, 0.1, 0.15 } }),
        held(55, {}, { { 51, 0.1, 0.15, 0.2, 0.15 } }),
        held(T.UNKNOWN_LEVEL, { { 51, 0.1, 0.15 } }),
      }).to_equal({ true, false, false })
    end)
  end)

  it("a grouped mob of a known size brings the whole group, and is always told", function()
    MOBS[41] = {
      id = 41,
      name = "Ghost",
      minLevel = 28,
      maxLevel = 28,
      rank = "normal",
      family = "Undead",
      react = { Horde = "neutral" },
      grouped = 6,
    }
    local function ghost(spawns, level)
      local i = input(spawns, level, "Horde", false)
      i.target = 41
      return T.Pull(i)
    end
    local alone, three =
      ghost({ { 41, 0.5, 0.5 } }, 28), ghost({ { 41, 0.5, 0.5 }, { 41, 0.505, 0.5 }, { 41, 0.5, 0.505 } }, 28)
    local text = T.Warning(alone, 40, 40)
    MOBS[41] = nil
    expect({ #alone.adds, #three.adds }).to_equal({ 5, 5 })
    expect(text).to_equal(
      "Ghost is level 28 (-12) with 5 Ghost (28) close by: likely a 6-mob pull. Pull the Ghosts first."
    )
  end)

  it("a mob spawned once walks one of its lines at a time", function()
    local i = place(
      0.5,
      0.5,
      28,
      "Horde",
      source({ { 3, 0.5, 0.5 } }, { { 1, 0.51, 0.2, 0.51, 0.8 }, { 1, 0.505, 0.2, 0.505, 0.8 } })
    )
    i.target = 3
    local count = 1
    i.source.Spawns = function()
      local out = {}
      for n = 1, count do
        out[n] = P(0.1, 0.1)
      end
      return out
    end
    local pull = T.Pull(i)
    expect({ #pull.adds, math.floor(pull.adds[1].yards + 0.5) }).to_equal({ 1, 5 })
    i.source, count = setmetatable({}, { __index = i.source }), 2
    expect(#T.Pull(i).adds).to_equal(2)
  end)

  it("a neutral mob that comes in groups brings its own kin, one that does not comes alone", function()
    local neutral = { Horde = "neutral", Alliance = "neutral" }
    MOBS[40] = {
      id = 40,
      name = "Specter",
      minLevel = 28,
      maxLevel = 28,
      rank = "normal",
      family = "Undead",
      react = neutral,
      grouped = true,
    }
    MOBS[41] =
      { id = 41, name = "Boar", minLevel = 28, maxLevel = 28, rank = "normal", family = "Boar", react = neutral }
    local function at(id, other)
      local i = place(0.5, 0.5, 28, "Horde", source({ { id, 0.5, 0.5 }, { id, 0.51, 0.5 }, { other, 0.5, 0.51 } }))
      i.target = id
      return names(T.Pull(i))
    end
    expect({ at(40, 41), at(41, 40) }).to_equal({ { "Specter" }, {} })
  end)

  it("names the strongest hostile patrol within 60 yards of a place, and the others that walk there", function()
    MOBS[42] =
      { id = 42, name = "Giant", minLevel = 38, maxLevel = 39, rank = "elite", family = "Giant", react = HOSTILE }
    local function at(x, patrols) return T.PatrolNear(place(x, 0.5, 30, "Horde", source({}, patrols)), 60) end
    local WALKS = { { 1, 0.5, 0.2, 0.5, 0.8 }, { 42, 0.5, 0.2, 0.5, 0.8 }, { 4, 0.5, 0.2, 0.5, 0.8 } }
    local mob, yards, more = at(0.55, WALKS)
    expect({ mob.name, math.floor(yards + 0.5), #more, more[1].name }).to_equal({ "Giant", 50, 1, "Steelsnap" })
    expect(at(0.57, WALKS) == nil).to_equal(true)
  end)
end)

describe("What stands on a spot: the pull of the most dangerous mob that reaches it", function()
  MOBS[30] = {
    id = 30,
    name = "Bloodfury Ripper",
    minLevel = 30,
    maxLevel = 30,
    rank = "elite",
    family = "Harpy",
    react = HOSTILE,
  }
  MOBS[31] = {
    id = 31,
    name = "Windreaver",
    minLevel = 60,
    maxLevel = 60,
    rank = "rareelite",
    family = "Elemental",
    react = HOSTILE,
  }
  MOBS[32] =
    { id = 32, name = "World Ender", minLevel = 63, maxLevel = 63, rank = "boss", family = "Demon", react = HOSTILE }
  MOBS[33] = {
    id = 33,
    name = "Nightmare Keeper",
    minLevel = 9999,
    maxLevel = 9999,
    rank = "elite",
    family = "Humanoid",
    react = HOSTILE,
  }
  MOBS[34] =
    { id = 34, name = "Scaled Panther", minLevel = 20, maxLevel = 43, rank = "normal", family = "Cat", react = HOSTILE }
  local function on(spawns, o)
    o = o or {}
    local i = input(spawns, o.level or 28, o.faction, nil, o.patrols)
    i.target, i.unique, i.targets = nil, nil, o.targets
    function i.source:Spawns(id)
      local out = {}
      for _, s in ipairs(spawns) do
        if s[1] == id then out[#out + 1] = { uiMapId = s[4] or 9, x = s[2], y = s[3] } end
      end
      return out
    end
    return i
  end
  local CASES = {
    { "nothing within reach", on({ { 1, 0.6, 0.5 } }), nil },
    { "only a friend", on({ { 4, 0.5, 0.5 } }), nil },
    {
      "the same guard to the faction it is hostile to",
      on({ { 4, 0.5, 0.5 } }, { faction = "Alliance" }),
      { "Freewind Brave" },
    },
    {
      "the elite 20 yards off, not the weaker mob 3 yards off, which joins it",
      on({ { 3, 0.503, 0.5 }, { 30, 0.52, 0.5 } }),
      { "Bloodfury Ripper", "Galak Mauler" },
    },
    { "a rare elite with one spawn point is there", on({ { 31, 0.52, 0.5 } }), { "Windreaver" } },
    {
      "one creature over several spawn points is likely at another: a rare elite",
      on({ { 31, 0.52, 0.5 }, { 31, 0.9, 0.9 }, { 3, 0.503, 0.5 } }),
      { "Galak Mauler" },
    },
    { "and a boss", on({ { 32, 0.52, 0.5 }, { 32, 0.9, 0.9 } }), nil },
    { "nor is a mob whose level no source knows", on({ { 33, 0.52, 0.5 }, { 33, 0.9, 0.9 } }), nil },
    {
      "nor does either count beside another mob: a boss",
      on({ { 3, 0.503, 0.5 }, { 32, 0.505, 0.5 }, { 32, 0.5, 0.505 }, { 32, 0.9, 0.9 } }),
      { "Galak Mauler" },
    },
    {
      "a mob whose level no source knows",
      on({ { 3, 0.503, 0.5 }, { 33, 0.505, 0.5 }, { 33, 0.5, 0.505 }, { 33, 0.9, 0.9 } }),
      { "Galak Mauler" },
    },
    {
      "one listed at a single point is there, with the weak mob beside it",
      on({ { 3, 0.503, 0.5 }, { 33, 0.505, 0.5 } }),
      { "Nightmare Keeper", "Galak Mauler" },
    },
    {
      "a mob that scales stands at the player's level beside its kin too: 20 yards of reach at 28, not the 35 its top has",
      on({ { 34, 0.5, 0.5 }, { 34, 0.522, 0.5 } }),
      { "Scaled Panther" },
    },
    {
      "the one creature the step asks for, listed 160 yards off, with what reaches the spot",
      on({ { 30, 0.66, 0.5 }, { 3, 0.503, 0.5 } }, { targets = { { npcId = 30, alone = true } } }),
      { "Bloodfury Ripper", "Galak Mauler" },
    },
    { "without the step's word it is out of reach", on({ { 30, 0.66, 0.5 }, { 3, 0.503, 0.5 } }), { "Galak Mauler" } },
    {
      "one the step asks for over 250 yards off is another place's",
      on({ { 30, 0.76, 0.5 } }, { targets = { { npcId = 30, alone = true } } }),
      nil,
    },
    { "or on another map", on({ { 30, 0.6, 0.5, 8 } }, { targets = { { npcId = 30, alone = true } } }), nil },
    {
      "an elite seen at several points in reach is the one the step asks for, not more of them",
      on({ { 30, 0.51, 0.5 }, { 30, 0.515, 0.5 } }, { targets = { { npcId = 30, alone = true } } }),
      { "Bloodfury Ripper" },
    },
    {
      "a camp's elite that drops the one thing the step asks for has its kin beside it",
      on({ { 30, 0.51, 0.5 }, { 30, 0.515, 0.5 } }, { targets = { { npcId = 30 } } }),
      { "Bloodfury Ripper", "Bloodfury Ripper" },
    },
    {
      "a rare over several points is met where the step sends for it, once",
      on({ { 31, 0.52, 0.5 }, { 31, 0.51, 0.5 } }, { targets = { { npcId = 31, alone = true } } }),
      { "Windreaver" },
    },
    {
      "an elite whose walk passes",
      on({ { 30, 0.9, 0.9 } }, { patrols = { { 30, 0.4, 0.51, 0.6, 0.51 } } }),
      { "Bloodfury Ripper" },
    },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local pull = T.Standing(c[2])
      local got = pull and names(pull)
      if pull then table.insert(got, 1, pull.target.name) end
      expect(got).to_equal(c[3])
    end)
  end

  it("a mob that scales stands at the player's level, kept within its range", function()
    local pull = T.Standing(on({ { 34, 0.5, 0.5 } }))
    expect({ pull.target.maxLevel, T.PullScore(pull, 28), T.Nearby(pull) }).to_equal({
      28,
      1,
      "Scaled Panther (level 28) nearby",
    })
  end)

  it(
    "says ?? for a level no source knows",
    function()
      expect(T.Nearby(T.Standing(on({ { 33, 0.5, 0.5 } })))).to_equal("Nightmare Keeper (level ?? elite) nearby")
    end
  )
end)
