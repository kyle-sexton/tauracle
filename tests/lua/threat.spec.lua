-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua

local T = __addon_ns.Threat

local function near(a, b) return math.abs(a - b) < 0.001 end

describe("Aggro radius", function()
  local CASES = {
    { "even level", 28, 28, 20 },
    { "two above", 30, 28, 22 },
    { "one below", 29, 30, 19 },
    { "far above caps at 45", 60, 10, 45 },
    { "far below floors at 5", 10, 40, 5 },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function() expect(T.Aggro(c[2], c[3])).to_equal(c[4]) end)
  end
end)

describe("Pull score: damage taken killing the pull one at a time, an even normal mob = 1", function()
  local CASES = {
    { "one even normal", { { 28, "normal" } }, 1 },
    { "two even normals", { { 28, "normal" }, { 28, "normal" } }, 3 },
    { "three even normals", { { 28, "normal" }, { 28, "normal" }, { 28, "normal" } }, 6 },
    { "one normal three above", { { 31, "normal" } }, 2.985984 },
    { "one even elite", { { 28, "elite" } }, 4.5 },
    { "one even rare", { { 28, "rare" } }, 1.8 },
    { "a +2 target with two +1 adds", { { 30, "normal" }, { 29, "normal" }, { 29, "normal" } }, 9.8496 },
    { "an elite and a normal: the normal dies first", { { 28, "elite" }, { 28, "normal" } }, 1 + 1.5 * 4 },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local mobs = {}
      for _, m in ipairs(c[2]) do mobs[#mobs + 1] = { level = m[1], rank = m[2] } end
      local score = T.Score(mobs, 28)
      expect({ c[1], near(score, c[3]) and c[3] or score }).to_equal({ c[1], c[3] })
    end)
  end
end)

local MOBS = {
  [1] = { id = 1, name = "Steelsnap", minLevel = 30, maxLevel = 30, rank = "normal", family = "Hyena", react = { Horde = "hostile", Alliance = "hostile" } },
  [2] = { id = 2, name = "Pesterhide Snarler", minLevel = 28, maxLevel = 29, rank = "normal", family = "Hyena", react = { Horde = "hostile", Alliance = "hostile" } },
  [3] = { id = 3, name = "Galak Mauler", minLevel = 27, maxLevel = 27, rank = "normal", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } },
  [4] = { id = 4, name = "Freewind Brave", minLevel = 30, maxLevel = 30, rank = "elite", family = "Humanoid", react = { Horde = "friendly", Alliance = "hostile" } },
  [5] = { id = 5, name = "Pesterhide Pup", minLevel = 10, maxLevel = 10, rank = "normal", family = "Hyena", react = { Horde = "hostile", Alliance = "hostile" } },
  [6] = { id = 6, name = "Galak Scout", minLevel = 10, maxLevel = 10, rank = "normal", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } },
}

local MAP_YARDS = 1000
local function source(spawns, patrols)
  return {
    Mob = function(_, id) return MOBS[id] end,
    Patrols = function(_, uiMapId)
      if uiMapId ~= 9 or not patrols then return nil end
      local out = {}
      for _, p in ipairs(patrols) do
        local points = {}
        for i = 2, #p, 2 do points[#points + 1] = { x = p[i], y = p[i + 1] } end
        out[#out + 1] = { npcId = p[1], points = points }
      end
      return out
    end,
    Near = function(_, _, x, y, dx, dy)
      local out = {}
      for _, s in ipairs(spawns) do
        if math.abs(s[2] - x) <= dx and math.abs(s[3] - y) <= dy then out[#out + 1] = { npcId = s[1], x = s[2], y = s[3] } end
      end
      return out
    end,
  }
end

local function input(spawns, level, faction, unique)
  return { target = 1, unique = unique ~= false, spot = { uiMapId = 9, x = 0.5, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS,
    level = level, faction = faction or "Horde", source = source(spawns) }
end

local function names(pull)
  local out = {}
  for _, a in ipairs(pull.adds) do out[#out + 1] = a.mob.name end
  table.sort(out)
  return out
end

describe("The expected pull around the target", function()
  local AROUND = {
    { 1, 0.5, 0.5 }, { 1, 0.505, 0.5 },
    { 2, 0.515, 0.5 }, { 2, 0.5, 0.52 }, { 2, 0.53, 0.5 },
    { 3, 0.5, 0.48 },
    { 4, 0.5, 0.501 },
    { 5, 0.5, 0.491 },
    { 6, 0.509, 0.5 },
  }
  local CASES = {
    { "Horde at 28: two Snarlers in aggro range, the gray Pup by its kin; not the Galak at 20 yards, the gray Scout, the Brave or Steelsnap's other spawn",
      input(AROUND, 28), { "Pesterhide Pup", "Pesterhide Snarler", "Pesterhide Snarler" } },
    { "Alliance at 28: the Brave at the target is hostile to them",
      input(AROUND, 28, "Alliance"), { "Freewind Brave", "Pesterhide Pup", "Pesterhide Snarler", "Pesterhide Snarler" } },
    { "Horde at 30: the Snarler at 20 yards is out of its 19-yard reach",
      input(AROUND, 30), { "Pesterhide Pup", "Pesterhide Snarler" } },
    { "Horde at 26: the Galak (27) reaches 21 yards",
      input(AROUND, 26), { "Galak Mauler", "Pesterhide Pup", "Pesterhide Snarler", "Pesterhide Snarler" } },
    { "a target that is not unique: its other spawn 5 yards off is one more",
      input(AROUND, 28, "Horde", false), { "Pesterhide Pup", "Pesterhide Snarler", "Pesterhide Snarler", "Steelsnap" } },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local pull = T.Pull(c[2])
      expect(pull.target.name).to_equal("Steelsnap")
      expect(names(pull)).to_equal(c[3])
    end)
  end

  it("is nil for a target the data does not know", function()
    local i = input(AROUND, 28)
    i.target = 99
    expect(T.Pull(i)).to_be_nil()
  end)

  it("is nil for a target friendly to the player, and a pull for the faction it is hostile to", function()
    local horde, alliance = input(AROUND, 28), input(AROUND, 28, "Alliance")
    horde.target, alliance.target = 4, 4
    expect(T.Pull(horde)).to_be_nil()
    expect(T.Pull(alliance).target.name).to_equal("Freewind Brave")
  end)
end)

describe("A patrol counts in the pull when its path passes within its reach of the spot", function()
  MOBS[8] = { id = 8, name = "Rok'Alim the Pounder", minLevel = 30, maxLevel = 30, rank = "normal", family = "Giant", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[9] = { id = 9, name = "Freewind Patrol", minLevel = 30, maxLevel = 30, rank = "normal", family = "Humanoid", react = { Horde = "friendly", Alliance = "hostile" } }
  local TARGET = { { 1, 0.5, 0.5 } }
  local function with(spawns, patrols, level)
    local i = input(spawns, level or 28)
    i.source = source(spawns, patrols)
    return i
  end
  local CASES = {
    { "a level 30 patrol walking 15 yards off: inside the 22 yards a +2 mob reaches at 28",
      with(TARGET, { { 8, 0.4, 0.515, 0.6, 0.515 } }), { "Rok'Alim the Pounder" } },
    { "the same path 25 yards off: outside its 22 yards", with(TARGET, { { 8, 0.4, 0.525, 0.6, 0.525 } }), {} },
    { "a path 23 yards off: outside its reach at 28, inside the 24 yards it reaches at 26", with(TARGET, { { 8, 0.4, 0.523, 0.6, 0.523 } }, 26), { "Rok'Alim the Pounder" } },
    { "the 23-yard path at 28", with(TARGET, { { 8, 0.4, 0.523, 0.6, 0.523 } }), {} },
    { "both ends 100 yards away, the leg between passes 10 yards off", with(TARGET, { { 8, 0.4, 0.51, 0.6, 0.51 } }), { "Rok'Alim the Pounder" } },
    { "a path of many legs counts once", with(TARGET, { { 8, 0.4, 0.51, 0.5, 0.51, 0.6, 0.51, 0.5, 0.49, 0.4, 0.51 } }), { "Rok'Alim the Pounder" } },
    { "a gray patrol of the target's family 8 yards off joins by kin", with(TARGET, { { 5, 0.4, 0.508, 0.6, 0.508 } }), { "Pesterhide Pup" } },
    { "a gray patrol of another family 8 yards off does not", with(TARGET, { { 6, 0.4, 0.508, 0.6, 0.508 } }), {} },
    { "a patrol friendly to the player is no add", with(TARGET, { { 9, 0.4, 0.505, 0.6, 0.505 } }), {} },
    { "the target's own patrol is the target, not an add", with(TARGET, { { 1, 0.4, 0.505, 0.6, 0.505 } }), {} },
    { "a patrol whose mob already stands in reach as a spawn is that mob, counted once",
      with({ { 1, 0.5, 0.5 }, { 8, 0.51, 0.5 } }, { { 8, 0.4, 0.505, 0.6, 0.505 } }), { "Rok'Alim the Pounder" } },
    { "two patrols of one mob are two mobs", with(TARGET, { { 8, 0.4, 0.51, 0.6, 0.51 }, { 8, 0.4, 0.49, 0.6, 0.49 } }),
      { "Rok'Alim the Pounder", "Rok'Alim the Pounder" } },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function() expect(names(T.Pull(c[2]))).to_equal(c[3]) end)
  end

  it("a patrol add is placed at the nearest point of its path, its distance the leg's", function()
    local pull = T.Pull(with(TARGET, { { 8, 0.4, 0.51, 0.6, 0.51 } }))
    local a = pull.adds[1]
    expect({ math.floor(a.yards + 0.5), math.floor(a.x * 1000 + 0.5), math.floor(a.y * 1000 + 0.5) }).to_equal({ 10, 500, 510 })
  end)

  it("a source with no patrols still assesses the spawns", function()
    local i = input(TARGET, 28)
    expect(#T.Pull(i).adds).to_equal(0)
  end)
end)

describe("The hostile mobs within reach of a spot count patrols too", function()
  it("a level 30 patrol 15 yards off is within reach at 28; 25 yards off it is not", function()
    local function around(y)
      return T.Around({ spot = { uiMapId = 9, x = 0.5, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = 28, faction = "Horde",
        source = source({}, { { 8, 0.4, y, 0.6, y } }) }).text
    end
    expect({ around(0.515), around(0.525) }).to_equal({ "1 hostile mob within reach: 1 Rok'Alim the Pounder (30)", "no hostile mob within reach" })
  end)
end)

describe("Hold and warning", function()
  local TWO_ADDS = { { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 } }
  local CASES = {
    { "a +2 target with two +1 adds at 28 is held until 32", input(TWO_ADDS, 28), 32,
      "Steelsnap is level 30 (+2) with 2 Pesterhide Snarler (29) close by: likely a 3-mob pull. Come back at 32, pull the Pesterhide Snarlers first, or bring help." },
    { "at 31 it still holds for 32", input(TWO_ADDS, 31), 32,
      "Steelsnap is level 30 (-1) with 2 Pesterhide Snarler (29) close by: likely a 3-mob pull. Come back at 32, pull the Pesterhide Snarlers first, or bring help." },
    { "at 32 it is released and still warns of the pull", input(TWO_ADDS, 32), 32,
      "Steelsnap is level 30 (-2) with 2 Pesterhide Snarler (29) close by: likely a 3-mob pull. Pull the Pesterhide Snarlers first." },
    { "the target alone at +2 is no hold and no warning", input({ { 1, 0.5, 0.5 } }, 28), 28, nil },
    { "the target alone at +3 is no hold but a warning", input({ { 1, 0.5, 0.5 } }, 27), 27,
      "Steelsnap is level 30 (+3): start it at full health." },
    { "the target alone at +4 is held until +3, the red rule's edge", input({ { 1, 0.5, 0.5 } }, 26), 27,
      "Steelsnap is level 30 (+4). Come back at 27 or bring help." },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local back = T.HoldUntil(c[2])
      expect(back).to_equal(c[3])
      expect(T.Warning(T.Pull(c[2]), c[2].level, back) or "none").to_equal(c[4] or "none")
    end)
  end

  it("an elite pull out of reach within the look-ahead says to skip it or bring help", function()
    MOBS[7] = { id = 7, name = "Fury Elite", minLevel = 40, maxLevel = 40, rank = "elite", family = "Demon", react = { Horde = "hostile" } }
    local i = input({ { 7, 0.5, 0.5 } }, 28)
    i.target = 7
    expect(T.HoldUntil(i)).to_be_nil()
    expect(T.Warning(T.Pull(i), 28, nil)).to_equal("Fury Elite (elite) is level 40 (+12). Skip it or bring help.")
  end)
end)

describe("A quest's threat: the median spot of each kill objective, the worst objective deciding", function()
  local SPOTS = {
    { 1, 0.2, 0.2 }, { 2, 0.205, 0.2 }, { 2, 0.2, 0.205 },
    { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 },
    { 1, 0.8, 0.8 },
    { 3, 0.3, 0.7 },
  }
  local function ctx(level)
    return { level = level, faction = "Horde", source = source(SPOTS), size = function(uiMapId) if uiMapId == 9 then return MAP_YARDS, MAP_YARDS end end }
  end
  local STEELSNAP = { npcs = { 1 }, need = 1, points = { { uiMapId = 9, x = 0.2, y = 0.2 }, { uiMapId = 9, x = 0.5, y = 0.5 }, { uiMapId = 9, x = 0.8, y = 0.8 } } }
  local GALAK = { npcs = { 3 }, need = 5, points = { { uiMapId = 9, x = 0.3, y = 0.7 } } }
  local CASES = {
    { "two of three Steelsnap spots hold two Snarlers: held until 32", { STEELSNAP }, 28, 32, 3 },
    { "the Galak alone is no hold", { GALAK }, 28, 28, 1 },
    { "with the Galak too, Steelsnap's objective decides", { GALAK, STEELSNAP }, 28, 32, 3 },
    { "on a map the size of which is unknown nothing is assessed", { { npcs = { 1 }, need = 1, points = { { uiMapId = 7, x = 0.2, y = 0.2 } } } }, 28, nil, nil },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local q = T.Quest(c[2], ctx(c[3]))
      expect({ q and q.back, q and (#q.pull.adds + 1) }).to_equal({ c[4], c[5] })
    end)
  end

  it("the curated data's own spawns of the target replace the quest data's points", function()
    local c = ctx(28)
    c.spawns = function(_, npcId)
      if npcId ~= 1 then return nil end
      return { { uiMapId = 9, x = 0.2, y = 0.2 }, { uiMapId = 9, x = 0.5, y = 0.5 }, { uiMapId = 9, x = 0.8, y = 0.8 } }
    end
    local lone = { npcs = { 1 }, need = 1, points = { { uiMapId = 9, x = 0.8, y = 0.8 } } }
    expect(T.Quest({ lone }, ctx(28)).back).to_equal(28)
    expect(T.Quest({ lone }, c).back).to_equal(32)
  end)

  it("the level a held quest names is the first at which the whole quest is released, though its median spot moves (28: A 6.22, B 8.73, C 7.55; 29: C's add out of reach, A 4.32 the median; 30: A 3)", function()
    MOBS[10] = { id = 10, name = "Even Giant", minLevel = 30, maxLevel = 30, rank = "normal", family = "Giant", react = { Horde = "hostile" } }
    MOBS[11] = { id = 11, name = "Galak Brute", minLevel = 28, maxLevel = 28, rank = "elite", family = "Humanoid", react = { Horde = "hostile" } }
    MOBS[12] = { id = 12, name = "High Wyvern", minLevel = 31, maxLevel = 31, rank = "normal", family = "Wyvern", react = { Horde = "hostile" } }
    local spawns = { { 1, 0.25, 0.5 }, { 10, 0.253, 0.5 }, { 1, 0.5, 0.5 }, { 11, 0.516, 0.5 }, { 1, 0.75, 0.5 }, { 12, 0.7725, 0.5 } }
    local o = { { npcs = { 1 }, need = 1, points = { { uiMapId = 9, x = 0.25, y = 0.5 }, { uiMapId = 9, x = 0.5, y = 0.5 }, { uiMapId = 9, x = 0.75, y = 0.5 } } } }
    local function at(level)
      local q = T.Quest(o, { level = level, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end })
      return { q.held, q.back }
    end
    expect({ at(28), at(29), at(30) }).to_equal({ { true, 30 }, { true, 30 }, { false, 30 } })
  end)

  it("an item dropped by two mobs is assessed per dropper, each with its own spots", function()
    local q = T.Quest({ { npcs = { 3, 1 }, need = 1, mobs = { { points = { { uiMapId = 9, x = 0.3, y = 0.7 } } },
      { points = { { uiMapId = 9, x = 0.5, y = 0.5 } } } } } }, ctx(28))
    expect({ q.pull.target.name, q.back }).to_equal({ "Galak Mauler", 28 })
  end)
end)

describe("The hostile mobs within reach of a spot, with no target (the death record)", function()
  local SPOTS = { { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 }, { 2, 0.53, 0.5 }, { 4, 0.5, 0.501 }, { 6, 0.509, 0.5 } }
  local CASES = {
    { "Horde at 28: Steelsnap and two Snarlers; not the far Snarler, the Brave or the gray Scout", 28, "Horde",
      "3 hostile mobs within reach: 1 Steelsnap (30), 2 Pesterhide Snarler (29)", 9.8496 },
    { "Alliance at 28: the Brave too", 28, "Alliance",
      "4 hostile mobs within reach: 1 Freewind Brave (elite, 30), 1 Steelsnap (30), 2 Pesterhide Snarler (29)", nil },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local around = T.Around({ spot = { uiMapId = 9, x = 0.5, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = c[2],
        faction = c[3], source = source(SPOTS) })
      expect(around.text).to_equal(c[4])
      if c[5] then expect(near(around.score, c[5])).to_equal(true) end
    end)
  end

  it("says so when none is near", function()
    local around = T.Around({ spot = { uiMapId = 9, x = 0.1, y = 0.1 }, width = MAP_YARDS, height = MAP_YARDS, level = 28,
      faction = "Horde", source = source(SPOTS) })
    expect({ around.text, around.score }).to_equal({ "no hostile mob within reach", 0 })
  end)
end)

describe("An NPC whose data spans more than SCALED_SPAN levels takes the level of the mob it stands by", function()
  MOBS[12] = { id = 12, name = "Imp Minion", minLevel = 10, maxLevel = 58, rank = "normal", family = "Demon", react = { Horde = "hostile", Alliance = "hostile" } }
  local SPOT = { { 1, 0.5, 0.5 }, { 12, 0.51, 0.5 } }

  it("is clamped into its range, a narrow one keeps its top", function()
    expect({ T.Level(MOBS[12], 34), T.Level(MOBS[12], 5), T.Level(MOBS[12], 70), T.Level(MOBS[2], 20), T.Level(MOBS[12]) })
      .to_equal({ 34, 10, 58, 29, 58 })
  end)

  it("scores and names a scaled add at the target's level, not its data's top", function()
    local pull = T.Pull(input(SPOT, 28))
    expect(names(pull)).to_equal({ "Imp Minion" })
    expect(near(T.PullScore(pull, 28), T.Score({ { level = 30, rank = "normal" }, { level = 30, rank = "normal" } }, 28))).to_equal(true)
    expect(T.Warning(pull, 28, 31)).to_equal("Steelsnap is level 30 (+2) with 1 Imp Minion (30) close by: likely a 2-mob pull. Come back at 31, pull the Imp Minion first, or bring help.")
  end)

  it("reads at the player's level in the danger text", function()
    local around = T.Around({ spot = { uiMapId = 9, x = 0.51, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = 28,
      faction = "Horde", source = source({ { 12, 0.51, 0.5 } }) })
    expect(around.text).to_equal("1 hostile mob within reach: 1 Imp Minion (28)")
  end)
end)

describe("Who stands in the pull: no fight with a friend, no rare in waiting, one creature per spawn point", function()
  MOBS[20] = { id = 20, name = "Elder Windshaper", minLevel = 20, maxLevel = 20, rank = "normal", family = "Humanoid", react = { Horde = "friendly", Alliance = "hostile" } }
  MOBS[21] = { id = 21, name = "Stormherald", minLevel = 30, maxLevel = 30, rank = "rare", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[22] = { id = 22, name = "Razorsnout", minLevel = 30, maxLevel = 30, rank = "rareelite", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[23] = { id = 23, name = "Drudger", minLevel = 26, maxLevel = 26, rank = "normal", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[24] = { id = 24, name = "Foreman", minLevel = 29, maxLevel = 29, rank = "normal", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } }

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

  it("a boss, or a mob whose level no source knows, listed at several points is no add beside a kill target; at its one point it is", function()
    MOBS[25] = { id = 25, name = "Thane", minLevel = 63, maxLevel = 63, rank = "boss", family = "Undead", react = { Horde = "hostile", Alliance = "hostile" } }
    MOBS[26] = { id = 26, name = "Nightmare", minLevel = 9999, maxLevel = 9999, rank = "elite", family = "Turtle", react = { Horde = "hostile", Alliance = "hostile" } }
    local function pull(points)
      local spawns = { { 1, 0.5, 0.5 }, { 25, 0.51, 0.5 }, { 26, 0.5, 0.51 } }
      local i = input(spawns, 28)
      function i.source:Spawns(id)
        local out = {}
        for n = 1, id == 1 and 1 or points do out[n] = { uiMapId = 9, x = 0.5, y = 0.5 } end
        return out
      end
      return names(T.Pull(i))
    end
    expect({ pull(2), pull(1) }).to_equal({ {}, { "Nightmare", "Thane" } })
  end)

  it("a mob listed on the target's own spawn point is that slot's other occupant, not an add", function()
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 23, 0.5, 0.5 } }, 28)))).to_equal({})
  end)

  it("a unique target's other spawn points are its own slots too", function()
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 1, 0.51, 0.5 }, { 23, 0.51, 0.5 } }, 28)))).to_equal({})
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 1, 0.51, 0.5 }, { 23, 0.51, 0.5 } }, 28, "Horde", false)))).to_equal({ "Steelsnap" })
  end)

  it("two mobs listed on one spawn point are one add, the stronger", function()
    expect(names(T.Pull(input({ { 1, 0.5, 0.5 }, { 23, 0.51, 0.5 }, { 24, 0.51, 0.5 } }, 28)))).to_equal({ "Foreman" })
  end)

  it("an objective any of several mobs fills is judged at the easiest one's typical spot", function()
    local spawns = { { 1, 0.2, 0.2 }, { 2, 0.205, 0.2 }, { 2, 0.2, 0.205 }, { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 }, { 3, 0.7, 0.7 } }
    local q = T.Quest({ { npcs = { 1, 3 }, need = 8, mobs = { { points = { { uiMapId = 9, x = 0.2, y = 0.2 }, { uiMapId = 9, x = 0.5, y = 0.5 } } },
      { points = { { uiMapId = 9, x = 0.7, y = 0.7 } } } } } },
      { level = 28, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end })
    expect({ q.pull.target.name, q.held }).to_equal({ "Galak Mauler", false })
  end)

  describe("a drop is judged on the easiest mobs that together yield it, drop rate times how many stand", function()
    local CAMP = { { 1, 0.2, 0.2 }, { 2, 0.205, 0.2 }, { 2, 0.2, 0.205 }, { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 }, { 3, 0.7, 0.7 }, { 3, 0.8, 0.8 } }
    local POINTS = { { points = { { uiMapId = 9, x = 0.2, y = 0.2 }, { uiMapId = 9, x = 0.5, y = 0.5 } } },
      { points = { { uiMapId = 9, x = 0.7, y = 0.7 }, { uiMapId = 9, x = 0.8, y = 0.8 } } } }
    local CASES = {
      { "the camp drops it 5 times as often", { 5, 1 }, "Steelsnap" },
      { "the loner drops it 5 times as often", { 1, 5 }, "Galak Mauler" },
      { "both yield it alike: the easiest", { 5, 4 }, "Galak Mauler" },
      { "no source gives a rate: the easiest", nil, "Galak Mauler" },
      { "a dropper without a rate is not the one farmed", { 5 }, "Steelsnap" },
    }
    for _, c in ipairs(CASES) do
      it(c[1], function()
        local q = T.Quest({ { npcs = { 1, 3 }, need = 1, mobs = POINTS, rates = c[2] } },
          { level = 28, faction = "Horde", source = source(CAMP), size = function() return MAP_YARDS, MAP_YARDS end })
        expect(q.pull.target.name).to_equal(c[3])
      end)
    end
  end)

  it("several light droppers stand in for the best one, and the hardest of them is the pull", function()
    local spawns, npcs, mobs = { { 1, 0.2, 0.2 }, { 1, 0.205, 0.2 }, { 1, 0.2, 0.205 } }, { 1, 3, 6 }, {}
    for i, at in ipairs({ { 0.2, 0.2 }, { 0.7, 0.7 }, { 0.9, 0.9 } }) do
      mobs[i] = { points = { { uiMapId = 9, x = at[1], y = at[2] } } }
      if i > 1 then spawns[#spawns + 1] = { npcs[i], at[1], at[2] } end
    end
    local q = T.Quest({ { npcs = npcs, need = 8, mobs = mobs, rates = { 10, 4, 4 } } },
      { level = 28, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end })
    expect(q.pull.target.name).to_equal("Galak Mauler")
  end)

  it("a dropper far out of the player's reach sets no measure, however well it drops", function()
    MOBS[20] = { id = 20, name = "Town Skunk", minLevel = 60, maxLevel = 60, rank = "normal", family = "Beast", react = { Horde = "hostile" } }
    local at = function(x) return { points = { { uiMapId = 9, x = x, y = x } } } end
    local q = T.Quest({ { npcs = { 3, 20 }, need = 8, mobs = { at(0.2), at(0.8) }, rates = { 5, 100 } } },
      { level = 28, faction = "Horde", source = source({ { 3, 0.2, 0.2 }, { 20, 0.8, 0.8 } }), size = function() return MAP_YARDS, MAP_YARDS end })
    MOBS[20] = nil
    expect(q.pull.target.name).to_equal("Galak Mauler")
  end)

  it("the measure is rate times how many stand, two thirds of the best", function()
    local function farmed(rates, stand)
      local npcs, mobs, spawns = { 3, 1 }, { { points = {} }, { points = {} } }, { { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 } }
      for i, n in ipairs(stand) do
        for _ = 1, n do mobs[i].points[#mobs[i].points + 1] = { uiMapId = 9, x = i == 1 and 0.1 or 0.5, y = i == 1 and 0.1 or 0.5 } end
      end
      return T.Quest({ { npcs = npcs, need = 8, mobs = mobs, rates = rates } },
        { level = 28, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end }).pull.target.name
    end
    expect(farmed({ 10, 5 }, { 1, 4 })).to_equal("Steelsnap")
    expect(farmed({ 8, 10 }, { 1, 1 })).to_equal("Galak Mauler")
  end)

  describe("a quest is judged near its arrow too", function()
    local POINTS = { { uiMapId = 9, x = 0.1, y = 0.1 }, { uiMapId = 9, x = 0.2, y = 0.1 }, { uiMapId = 9, x = 0.3, y = 0.1 }, { uiMapId = 9, x = 0.8, y = 0.8 } }
    local PACK = { { 2, 0.805, 0.8 }, { 2, 0.8, 0.805 } }
    local function judged(arrows, points, spawns, level)
      return T.Quest({ { npcs = { 1 }, need = 8, points = points, arrows = arrows } },
        { level = level or 28, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end })
    end
    local function arrow(x, y) return { { uiMapId = 9, x = x, y = y } } end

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
      local q = T.Quest({ { npcs = { 1 }, need = 8, points = { POINTS[1] }, arrows = arrow(0.1, 0.1) }, { npcs = { 1 }, need = 8, points = { POINTS[4] }, arrows = arrow(0.1, 0.1) } },
        { level = 33, faction = "Horde", source = source(PACK), size = function() return MAP_YARDS, MAP_YARDS end })
      expect({ q.held, #q.pull.adds }).to_equal({ false, 2 })
    end)
    it("droppers near the arrow are met together, each weighed by its drop rate", function()
      local spawns = { { 2, 0.805, 0.8 }, { 2, 0.8, 0.805 } }
      local mobs = { { points = { { uiMapId = 9, x = 0.8, y = 0.8 } } }, { points = { { uiMapId = 9, x = 0.7, y = 0.8 } } } }
      local function told(rates)
        return T.Quest({ { npcs = { 1, 3 }, need = 8, mobs = mobs, rates = rates, arrows = arrow(0.75, 0.8) } },
          { level = 33, faction = "Horde", source = source(spawns), size = function() return MAP_YARDS, MAP_YARDS end }).pull.target.name
      end
      expect({ told({ 10, 9 }), told({ 9, 10 }) }).to_equal({ "Steelsnap", "Galak Mauler" })
    end)
    it("an arrow within reach of a mob far out of the player's league holds the quest", function()
      MOBS[21] = { id = 21, name = "Town Guard", minLevel = 55, maxLevel = 55, rank = "normal", family = "Humanoid", react = { Horde = "hostile" } }
      local q = judged(arrow(0.1, 0.14), POINTS, { { 21, 0.1, 0.15 } }, 33)
      MOBS[21] = nil
      expect({ q.held, q.back == nil, q.pull.target.name }).to_equal({ true, true, "Town Guard" })
    end)
    it("a mob that only walks past the arrow, or whose level nobody knows, holds nothing there", function()
      local function held(level, spawns, patrols)
        MOBS[21] = { id = 21, name = "Passer-by", minLevel = level, maxLevel = level, rank = "normal", family = "Humanoid", react = { Horde = "hostile" } }
        local q = T.Quest({ { npcs = { 1 }, need = 8, mobs = { { points = POINTS } }, arrows = arrow(0.1, 0.14) } },
          { level = 33, faction = "Horde", source = source(spawns, patrols), size = function() return MAP_YARDS, MAP_YARDS end })
        MOBS[21] = nil
        return q.held
      end
      expect({ held(55, { { 21, 0.1, 0.15 } }), held(55, {}, { { 21, 0.1, 0.15, 0.2, 0.15 } }), held(T.UNKNOWN_LEVEL, { { 21, 0.1, 0.15 } }) }).to_equal({ true, false, false })
    end)
  end)

  it("a grouped mob of a known size brings the whole group, and is always told", function()
    MOBS[41] = { id = 41, name = "Ghost", minLevel = 28, maxLevel = 28, rank = "normal", family = "Undead", react = { Horde = "neutral" }, grouped = 6 }
    local function ghost(spawns, level)
      local i = input(spawns, level, "Horde", false)
      i.target = 41
      return T.Pull(i)
    end
    local alone, three = ghost({ { 41, 0.5, 0.5 } }, 28), ghost({ { 41, 0.5, 0.5 }, { 41, 0.505, 0.5 }, { 41, 0.5, 0.505 } }, 28)
    local text = T.Warning(alone, 40, 40)
    MOBS[41] = nil
    expect({ #alone.adds, #three.adds }).to_equal({ 5, 5 })
    expect(text).to_equal("Ghost is level 28 (-12) with 5 Ghost (28) close by: likely a 6-mob pull. Pull the Ghosts first.")
  end)

  it("a mob spawned once walks one of its lines at a time", function()
    local input = { target = 3, spot = { uiMapId = 9, x = 0.5, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = 28, faction = "Horde",
      source = source({ { 3, 0.5, 0.5 } }, { { 1, 0.51, 0.2, 0.51, 0.8 }, { 1, 0.505, 0.2, 0.505, 0.8 } }) }
    local count = 1
    input.source.Spawns = function() local out = {} for i = 1, count do out[i] = { uiMapId = 9, x = 0.1, y = 0.1 } end return out end
    local pull = T.Pull(input)
    expect({ #pull.adds, math.floor(pull.adds[1].yards + 0.5) }).to_equal({ 1, 5 })
    input.source, count = setmetatable({}, { __index = input.source }), 2
    expect(#T.Pull(input).adds).to_equal(2)
  end)

  it("a neutral mob that comes in groups brings its own kin, one that does not comes alone", function()
    local neutral = { Horde = "neutral", Alliance = "neutral" }
    MOBS[40] = { id = 40, name = "Specter", minLevel = 28, maxLevel = 28, rank = "normal", family = "Undead", react = neutral, grouped = true }
    MOBS[41] = { id = 41, name = "Boar", minLevel = 28, maxLevel = 28, rank = "normal", family = "Boar", react = neutral }
    local function at(id, other) return names(T.Pull({ target = id, spot = { uiMapId = 9, x = 0.5, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = 28, faction = "Horde",
      source = source({ { id, 0.5, 0.5 }, { id, 0.51, 0.5 }, { other, 0.5, 0.51 } }) })) end
    expect({ at(40, 41), at(41, 40) }).to_equal({ { "Specter" }, {} })
  end)

  it("names the strongest hostile patrol within 60 yards of a place, and the others that walk there", function()
    MOBS[42] = { id = 42, name = "Giant", minLevel = 38, maxLevel = 39, rank = "elite", family = "Giant", react = { Horde = "hostile", Alliance = "hostile" } }
    local function at(x, patrols) return T.PatrolNear({ spot = { uiMapId = 9, x = x, y = 0.5 }, width = MAP_YARDS, height = MAP_YARDS, level = 30, faction = "Horde", source = source({}, patrols) }, 60) end
    local WALKS = { { 1, 0.5, 0.2, 0.5, 0.8 }, { 42, 0.5, 0.2, 0.5, 0.8 }, { 4, 0.5, 0.2, 0.5, 0.8 } }
    local mob, yards, more = at(0.55, WALKS)
    expect({ mob.name, math.floor(yards + 0.5), #more, more[1].name }).to_equal({ "Giant", 50, 1, "Steelsnap" })
    expect(at(0.57, WALKS) == nil).to_equal(true)
  end)
end)

describe("What stands on a spot: the pull of the most dangerous mob that reaches it", function()
  MOBS[30] = { id = 30, name = "Bloodfury Ripper", minLevel = 30, maxLevel = 30, rank = "elite", family = "Harpy", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[31] = { id = 31, name = "Windreaver", minLevel = 60, maxLevel = 60, rank = "rareelite", family = "Elemental", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[32] = { id = 32, name = "World Ender", minLevel = 63, maxLevel = 63, rank = "boss", family = "Demon", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[33] = { id = 33, name = "Nightmare Keeper", minLevel = 9999, maxLevel = 9999, rank = "elite", family = "Humanoid", react = { Horde = "hostile", Alliance = "hostile" } }
  MOBS[34] = { id = 34, name = "Scaled Panther", minLevel = 20, maxLevel = 43, rank = "normal", family = "Cat", react = { Horde = "hostile", Alliance = "hostile" } }
  local function on(spawns, o)
    o = o or {}
    local i = input(spawns, o.level or 28, o.faction)
    i.target, i.unique, i.targets = nil, nil, o.targets
    i.source = source(spawns, o.patrols)
    function i.source:Spawns(id)
      local out = {}
      for _, s in ipairs(spawns) do if s[1] == id then out[#out + 1] = { uiMapId = s[4] or 9, x = s[2], y = s[3] } end end
      return out
    end
    return i
  end
  local CASES = {
    { "nothing within reach", on({ { 1, 0.6, 0.5 } }), nil },
    { "only a friend", on({ { 4, 0.5, 0.5 } }), nil },
    { "the same guard to the faction it is hostile to", on({ { 4, 0.5, 0.5 } }, { faction = "Alliance" }), { "Freewind Brave" } },
    { "the elite 20 yards off, not the weaker mob 3 yards off, which joins it", on({ { 3, 0.503, 0.5 }, { 30, 0.52, 0.5 } }), { "Bloodfury Ripper", "Galak Mauler" } },
    { "a rare elite with one spawn point is there", on({ { 31, 0.52, 0.5 } }), { "Windreaver" } },
    { "one creature over several spawn points is likely at another: a rare elite", on({ { 31, 0.52, 0.5 }, { 31, 0.9, 0.9 }, { 3, 0.503, 0.5 } }), { "Galak Mauler" } },
    { "and a boss", on({ { 32, 0.52, 0.5 }, { 32, 0.9, 0.9 } }), nil },
    { "nor is a mob whose level no source knows", on({ { 33, 0.52, 0.5 }, { 33, 0.9, 0.9 } }), nil },
    { "nor does either count beside another mob: a boss", on({ { 3, 0.503, 0.5 }, { 32, 0.505, 0.5 }, { 32, 0.5, 0.505 }, { 32, 0.9, 0.9 } }), { "Galak Mauler" } },
    { "a mob whose level no source knows", on({ { 3, 0.503, 0.5 }, { 33, 0.505, 0.5 }, { 33, 0.5, 0.505 }, { 33, 0.9, 0.9 } }), { "Galak Mauler" } },
    { "one listed at a single point is there, with the weak mob beside it", on({ { 3, 0.503, 0.5 }, { 33, 0.505, 0.5 } }), { "Nightmare Keeper", "Galak Mauler" } },
    { "a mob that scales stands at the player's level beside its kin too: 20 yards of reach at 28, not the 35 its top has", on({ { 34, 0.5, 0.5 }, { 34, 0.522, 0.5 } }), { "Scaled Panther" } },
    { "the one creature the step asks for, listed 160 yards off, with what reaches the spot", on({ { 30, 0.66, 0.5 }, { 3, 0.503, 0.5 } }, { targets = { { npcId = 30, alone = true } } }), { "Bloodfury Ripper", "Galak Mauler" } },
    { "without the step's word it is out of reach", on({ { 30, 0.66, 0.5 }, { 3, 0.503, 0.5 } }), { "Galak Mauler" } },
    { "one the step asks for over 250 yards off is another place's", on({ { 30, 0.76, 0.5 } }, { targets = { { npcId = 30, alone = true } } }), nil },
    { "or on another map", on({ { 30, 0.6, 0.5, 8 } }, { targets = { { npcId = 30, alone = true } } }), nil },
    { "an elite seen at several points in reach is the one the step asks for, not more of them", on({ { 30, 0.51, 0.5 }, { 30, 0.515, 0.5 } }, { targets = { { npcId = 30, alone = true } } }), { "Bloodfury Ripper" } },
    { "a camp's elite that drops the one thing the step asks for has its kin beside it", on({ { 30, 0.51, 0.5 }, { 30, 0.515, 0.5 } }, { targets = { { npcId = 30 } } }), { "Bloodfury Ripper", "Bloodfury Ripper" } },
    { "a rare over several points is met where the step sends for it, once", on({ { 31, 0.52, 0.5 }, { 31, 0.51, 0.5 } }, { targets = { { npcId = 31, alone = true } } }), { "Windreaver" } },
    { "an elite whose walk passes", on({ { 30, 0.9, 0.9 } }, { patrols = { { 30, 0.4, 0.51, 0.6, 0.51 } } }), { "Bloodfury Ripper" } },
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
    expect({ pull.target.maxLevel, T.PullScore(pull, 28), T.Nearby(pull) }).to_equal({ 28, 1, "Scaled Panther (level 28) nearby" })
  end)

  it("says ?? for a level no source knows", function()
    expect(T.Nearby(T.Standing(on({ { 33, 0.5, 0.5 } })))).to_equal("Nightmare Keeper (level ?? elite) nearby")
  end)
end)
