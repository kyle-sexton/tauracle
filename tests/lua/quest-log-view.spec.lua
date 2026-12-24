-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/LogView.lua

local ns = __addon_ns
local api = ns.ClientApi
local View = ns.QuestLogView

local function row(id, fields)
  local r = { id = id, name = "Quest " .. id, bucket = "keep" }
  for k, v in pairs(fields or {}) do
    r[k] = v
  end
  return r
end

local function shape(groups)
  local out = {}
  for i, g in ipairs(groups) do
    local ids = {}
    for j, q in ipairs(g.quests) do
      ids[j] = q.id
    end
    out[i] = { g.title, ids }
  end
  return out
end

local horde = {
  row(865, { name = "Raptor Horns", level = 18, zone = "The Barrens", yards = 900 }),
  row(
    819,
    { name = "Chen's Empty Keg", level = 15, zone = "The Barrens", yards = 400, complete = true, bucket = "turnin" }
  ),
  row(845, { name = "The Zhevra", level = 15, zone = "The Barrens", yards = 400 }),
  row(99048, { name = "A Missing Hand", level = 9, zone = "Durotar", yards = 2000, bucket = "abandon" }),
  row(6382, { name = "The Ashenvale Hunt", level = 22, zone = "Ashenvale" }),
  row(1062, { name = "Goblin Invaders", level = 20, zone = "Stonetalon Mountains" }),
  row(5041, { name = "Supplies for the Crossroads", zone = "The Barrens", yards = 650 }),
  row(7777, { name = "No Zone Close By", level = 16, yards = 100 }),
}
local alliance = {
  row(12, { name = "The People's Militia", level = 14, zone = "Westfall", yards = 300, rank = 40 }),
  row(64, { name = "The Forgotten Heirloom", level = 15, zone = "Westfall", yards = 1200, rank = 12 }),
  row(36, {
    name = "Westfall Stew",
    level = 14,
    zone = "Westfall",
    yards = 80,
    complete = true,
    bucket = "turnin",
    onTheWay = true,
  }),
  row(22, { name = "Goretusk Liver Pie", level = 12, zone = "Westfall", yards = 250, onTheWay = true }),
  row(83, { name = "Red Linen Goods", level = 9, zone = "Elwynn Forest", yards = 3000 }),
  row(4740, { name = "WANTED: Murkdeep!", level = 18, zone = "Darkshore" }),
}

describe("Quest log view: Next up", function()
  it(
    "lists the route's quests in route order, then those on the way nearest first, then the rest nearest first",
    function()
      expect(shape(View.Groups(alliance, "next"))).to_equal({
        { "On the route", { 64, 12 } },
        { "On the way", { 36, 22 } },
        { "Elsewhere", { 83, 4740 } },
      })
    end
  )

  it("is the view for no saved choice or one it does not know, and leaves out an empty group", function()
    expect(View.Known(nil)).to_equal("next")
    expect(View.Known("byLatest")).to_equal("next")
    expect(shape(View.Groups({ row(1, { yards = 5 }) }, "byLatest"))).to_equal({ { "Elsewhere", { 1 } } })
  end)
end)

describe("Quest log view: By zone", function()
  it(
    "orders zones by their nearest quest, zones with no distance by name after them, no known zone last; level within",
    function()
      expect(shape(View.Groups(horde, "zone"))).to_equal({
        { "The Barrens", { 819, 845, 865, 5041 } },
        { "Durotar", { 99048 } },
        { "Ashenvale", { 6382 } },
        { "Stonetalon Mountains", { 1062 } },
        { "Zone not known", { 7777 } },
      })
    end
  )

  it(
    "groups an Alliance log the same way",
    function()
      expect(shape(View.Groups(alliance, "zone"))).to_equal({
        { "Westfall", { 22, 12, 36, 64 } },
        { "Elwynn Forest", { 83 } },
        { "Darkshore", { 4740 } },
      })
    end
  )
end)

describe("Quest log view: By level", function()
  it("groups by difficulty color from gray to red, unknown level last, lowest level first within each", function()
    local rows = {
      row(1, { level = 9, difficulty = "trivial" }),
      row(2, { level = 20, difficulty = "fair" }),
      row(3, { level = 16, difficulty = "easy" }),
      row(4, { level = 18, difficulty = "fair" }),
      row(5, { level = 25, difficulty = "impossible" }),
      row(6, {}),
      row(7, { level = 22, difficulty = "difficult" }),
      row(8, { level = 18, difficulty = "fair" }),
    }
    expect(shape(View.Groups(rows, "level"))).to_equal({
      { "Gray", { 1 } },
      { "Green", { 3 } },
      { "Yellow", { 4, 8, 2 } },
      { "Orange", { 7 } },
      { "Red", { 5 } },
      { "Level not known", { 6 } },
    })
  end)
end)

describe("Quest log view: Nearest", function()
  it(
    "lists every quest nearest first (a finished one by its turn-in), no known distance last, ties by level then id",
    function()
      expect(shape(View.Groups(horde, "nearest"))).to_equal({
        { "Nearest first", { 7777, 819, 845, 5041, 865, 99048, 1062, 6382 } },
      })
    end
  )
end)

describe("Quest log view: an empty log", function()
  it("has no groups in any view", function()
    for _, v in ipairs(View.VIEWS) do
      expect(View.Groups({}, v.value)).to_equal({})
    end
  end)
end)

describe("Quest difficulty color", function()
  it("follows Questie's level estimate when the game gives no difficulty", function()
    api.QuestDifficulty = nil
    local cases = {
      { 29, "impossible" },
      { 28, "difficult" },
      { 27, "difficult" },
      { 26, "fair" },
      { 22, "fair" },
      { 21, "easy" },
      { 17, "easy" },
      { 16, "trivial" },
      { -1, "fair" },
    }
    for _, c in ipairs(cases) do
      expect({ c[1], ns.QuestRules.Difficulty(1, c[1], 24, 7) }).to_equal({ c[1], c[2] })
    end
    expect(ns.QuestRules.Difficulty(1, nil, 24, 7)).to_be_nil()
  end)

  it("takes the game's own difficulty over the level", function()
    api.QuestDifficulty = function() return "easy" end
    expect(ns.QuestRules.Difficulty(1, 30, 24, 7)).to_equal("easy")
    api.QuestDifficulty = nil
  end)
end)
