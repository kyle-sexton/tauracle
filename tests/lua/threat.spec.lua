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
local function source(spawns)
  return {
    Mob = function(_, id) return MOBS[id] end,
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
    { "Horde at 28: two Snarlers in aggro range, the grey Pup by its kin; not the Galak at 20 yards, the grey Scout, the Brave or Steelsnap's other spawn",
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

  it("an item dropped by two mobs is assessed per dropper, each with its own spots", function()
    local q = T.Quest({ { npcs = { 3, 1 }, need = 1, mobs = { { points = { { uiMapId = 9, x = 0.3, y = 0.7 } } },
      { points = { { uiMapId = 9, x = 0.5, y = 0.5 } } } } } }, ctx(28))
    expect({ q.pull.target.name, q.back }).to_equal({ "Galak Mauler", 28 })
  end)
end)

describe("The hostile mobs within reach of a spot, with no target (the death record)", function()
  local SPOTS = { { 1, 0.5, 0.5 }, { 2, 0.505, 0.5 }, { 2, 0.5, 0.505 }, { 2, 0.53, 0.5 }, { 4, 0.5, 0.501 }, { 6, 0.509, 0.5 } }
  local CASES = {
    { "Horde at 28: Steelsnap and two Snarlers; not the far Snarler, the Brave or the grey Scout", 28, "Horde",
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
