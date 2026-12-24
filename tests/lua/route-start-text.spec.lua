-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

local ns = __addon_ns

local function item(name, ...)
  local from = {}
  for i, s in ipairs({ ... }) do
    from[i] = { kind = s[1], name = s[2] }
  end
  return { id = 1, name = name, from = from }
end

local CASES = {
  {
    "one mob",
    item("Assassination Note", { "npc", "Galak Messenger" }),
    false,
    "Kill Galak Messenger, loot and use Assassination Note",
  },
  {
    "either of two mobs",
    item("Dull Storm Orb", { "npc", "Witch" }, { "npc", "Eggtender" }),
    false,
    "Kill Witch or Eggtender, loot and use Dull Storm Orb",
  },
  {
    "any of many mobs",
    item("Carapace", { "npc", "Searcher" }, { "npc", "Hive Drone" }, { "npc", "Creeper" }),
    false,
    "Kill Searcher or others, loot and use Carapace",
  },
  {
    "a chest",
    item("Aged Envelope", { "object", "Benedict's Chest" }),
    false,
    "Open Benedict's Chest, loot and use Aged Envelope",
  },
  {
    "the item itself on the ground",
    item("Dirt-stained Map", { "object", "Dirt-stained Map" }),
    false,
    "Loot and use Dirt-stained Map",
  },
  { "another quest's reward", item("Tome of Valor", { "quest", "The Tome of Valor" }), false, nil },
  { "no known source", item("Odd Note"), false, nil },
  {
    "a mob, with the item in the bags",
    item("Assassination Note", { "npc", "Galak Messenger" }),
    true,
    "Use Assassination Note",
  },
}

describe("How to get an item that starts a quest", function()
  for _, case in ipairs(CASES) do
    it("from " .. case[1], function() expect(ns.RoutePort.StartText(case[2], case[3])).to_equal(case[4]) end)
  end
  it("says nothing of a mob on a step that also takes the turn-in, unless the item is in the bags", function()
    local book = item("An Old History Book", { "npc", "Lord Malathrom" })
    local step = { elements = { { kind = "accept", questId = 337 }, { kind = "turnin", questId = 337 } } }
    expect(ns.RoutePort.StartText(book, false, step, 337)).to_be_nil()
    expect(ns.RoutePort.StartText(book, true, step, 337)).to_equal("Use An Old History Book")
  end)
end)
