-- synthetic
-- A small compiled route in the shape tools/route.mjs writes (Generated/Route.lua), for the Route specs.
-- Tauren start in Mulgore over two chained guides; a Durotar guide (Orc/Troll), a survival Tauren guide and
-- an Alliance guide must not be picked for a Tauren standard route.
local _, ns = ...

local function w(x, y, zx, zy)
  return { uiMapId = 1412, instance = 1, x = x, y = y, zone = "Mulgore", zx = zx, zy = zy, space = "world" }
end
local function z(zx, zy) return { zone = "Mulgore", zx = zx, zy = zy, uiMapId = 1412, space = "map" } end
local function s(t)
  t.elements = t.elements or {}
  t.guards = t.guards or {}
  t.warnings = t.warnings or {}
  return t
end
local function accept(q, filter) return { kind = "accept", questId = q, text = "Accept " .. q, filter = filter } end
local function complete(q, o, filter) return { kind = "complete", questId = q, objective = o, filter = filter } end
local function turnin(q, filter) return { kind = "turnin", questId = q, text = "Turn in " .. q, filter = filter } end
local function xp(level, amount) return { kind = "xp", level = level, xp = amount, text = "Grind to level " .. level } end

ns.GeneratedRoute = {
  rxp = { version = "fixture", hash = "0000000000000000" },
  guides = {
    { name = "1-6 Durotar", faction = "Horde", variant = "standard", defaultfor = "Troll/Orc", filter = "Horde", next = "6-10 Durotar",
      steps = {
        s({ text = "Talk to the Orc trainer", point = z(0.42, 0.68), elements = { accept(4641) } }),
        s({ elements = { complete(4641, 1) } }),
      } },
    { name = "1-6 Shadowglen", faction = "Alliance", variant = "standard", defaultfor = "NightElf", filter = "Alliance",
      steps = { s({ elements = { accept(456) } }) } },
    { name = "1-6 Mulgore", faction = "Horde", variant = "standard", defaultfor = "Tauren", filter = "Horde",
      next = "6-12 Mulgore;6-13 Mulgore",
      steps = {
        s({ filter = "!Tauren", completewith = "next", text = "This guide is meant for Tauren", point = w(-259.85, -2914.28, 0.4492, 0.7712) }),
        s({ text = "Talk to Grull Hawkwind", point = w(-259.85, -2914.28, 0.4492, 0.7712), elements = { accept(747) } }),
        s({ text = "Talk to Chief Hawkwind", point = w(-221.83, -2878.31, 0.4418, 0.7607), elements = { accept(752) } }),
        s({ filter = "Warrior/Shaman", completewith = "next", text = "Loot vendor items", elements = { { kind = "text", text = "vendor" } } }),
        s({ filter = "Warrior", text = "Train Battle Shout", elements = { { kind = "text", text = "Train Battle Shout" } } }),
        s({ completewith = "next", text = "Kill Plainstriders on the way", elements = { complete(747, 1), complete(747, 2) } }),
        s({ text = "Talk to Greatmother Hawkwind", point = w(-522.37, -3052.65, 0.5003, 0.8116), elements = { turnin(752), accept(753) } }),
        s({ text = "Loot the Water Pitcher", point = w(-532.14, -3059.84, 0.5022, 0.8137), elements = { complete(753, 1) } }),
        s({ text = "Kill Plainstriders", point = w(-385.20, -3117.38, 0.4736, 0.8310),
          warnings = { "Plainstriders hit hard at level 1" }, elements = { complete(747, 1), complete(747, 2) } }),
        s({ text = "Talk to Grull Hawkwind", point = w(-259.85, -2914.28, 0.4492, 0.7712), elements = {
          turnin(747, "Druid"), turnin(747, "!Druid"), accept(3091, "Warrior"), accept(3094, "Druid"), accept(750), accept(9999, "Orc"),
        } }),
        s({ text = "Vendor trash", point = w(-279.37, -2893.73, 0.4530, 0.7652), elements = { { kind = "text", text = "Vendor trash" } } }),
        s({ text = "Talk to Chief Hawkwind", point = w(-221.83, -2878.31, 0.4418, 0.7607), elements = { turnin(753), accept(755) } }),
        s({ optional = true, guards = { { kind = "isOnQuest", questId = 750 } }, elements = { xp(3, 300) } }),
        s({ completewith = "next", elements = { complete(750, 1) } }),
        s({ text = "Talk to Seer Graytongue", point = w(-139.63, -3430.08, 0.4258, 0.9218),
          warnings = { "This starts a timed quest" }, elements = { turnin(755), accept(757), accept(95805) } }),
        s({ text = "Use the Totem of Hawkwind", elements = { complete(757, 1) } }),
        s({ text = "Find Grace of An'she and Mu'sha", point = z(0.4460, 0.9086), elements = { complete(95805, 1) } }),
        s({ text = "Talk to Seer Graytongue", elements = { turnin(757), turnin(95805), accept(763) } }),
        s({ text = "Kill Mountain Cougars", point = z(0.4321, 0.8926), elements = { complete(750, 1) } }),
        s({ text = "Talk to Grull Hawkwind", elements = { turnin(750), accept(751) } }),
        s({ guards = { { kind = "belowlevel", level = 4 } }, text = "Grind to level 4", elements = { xp(4) } }),
        s({ text = "Kill Battleboars", point = z(0.5340, 0.7990), elements = { complete(751, 1) } }),
        s({ text = "Talk to Grull Hawkwind", elements = { turnin(751), accept(3376) } }),
        s({ text = "Kill Chief Sharptusk Thornmantle", point = z(0.6340, 0.8240),
          warnings = { "Chief Sharptusk Thornmantle is level 5" }, elements = { complete(3376, 1) } }),
        s({ text = "Grind until 400xp short of level 6", elements = { xp(6, -400) } }),
        s({ guards = { { kind = "isQuestTurnedIn", questId = 3376 } }, text = "Skipped until Thornmantle is turned in", elements = { accept(1) } }),
        s({ text = "Talk to Grull Hawkwind", elements = { turnin(3376), turnin(763) } }),
        s({ text = "Grind to level 6", elements = { xp(6) } }),
      } },
    { name = "6-12 Mulgore", faction = "Horde", variant = "standard", defaultfor = "Tauren", filter = "Horde", next = "12-17 The Barrens",
      steps = {
        s({ text = "Run to Bloodhoof Village", point = z(0.4720, 0.6020), elements = { { kind = "text", text = "Run" } } }),
        s({ text = "Talk to Harken Windtotem", point = z(0.4800, 0.5950), elements = { accept(761) } }),
        s({ text = "Talk to Morin Cloudstalker", elements = { accept(743), accept(5928, "Druid") } }),
        s({ text = "Kill Swoops", point = z(0.4300, 0.4900), elements = { complete(761, 1) } }),
        s({ text = "Kill Windfury Harpies", point = z(0.4000, 0.3900), warnings = { "Harpies come in pairs" }, elements = { complete(743, 1), complete(743, 2) } }),
        s({ filter = "Druid", text = "Travel to Moonglade", elements = { complete(5928, 1) } }),
        s({ text = "Talk to Harken Windtotem", elements = { turnin(761) } }),
        s({ text = "Talk to Morin Cloudstalker", elements = { turnin(743), accept(744) } }),
        s({ text = "Kill Windfury Matriarchs", elements = { complete(744, 1) } }),
        s({ filter = "Druid", text = "Talk to Turak Runetotem", elements = { turnin(5928), accept(5922) } }),
        s({ filter = "Druid", text = "Learn Bear Form's lesson", elements = { complete(5922, 1) } }),
        s({ text = "Talk to Morin Cloudstalker", elements = { turnin(744) } }),
        s({ text = "Grind to level 8", elements = { xp(8) } }),
        s({ text = "Talk to Baine Bloodhoof", elements = { accept(6361) } }),
        s({ text = "Collect the hides", elements = { complete(6361, 1) } }),
        s({ text = "Turn in the hides", elements = { turnin(6361) } }),
        s({ text = "Grind to level 10", elements = { xp(10) } }),
      } },
    { name = "1-6 Tauren", faction = "Horde", variant = "survival", defaultfor = "Tauren", filter = "Horde", next = "6-13 Tauren",
      steps = {
        s({ text = "Talk to Grull Hawkwind", warnings = { "Stay away from the Battleboars" }, elements = { accept(747) } }),
      } },
  },
}
