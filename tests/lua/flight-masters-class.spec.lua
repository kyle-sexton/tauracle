-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua

-- Which flight master a character flies from, by faction, class and the paths it knows, on QuestieDB's own rows for
-- Moonglade (every one flagged a flight master) and the taxi nodes around it. Bunthen Plainswind and Silva Fil'naveth
-- are not taxi nodes: each flies only druids of one faction, by gossip, to one city, with no path to learn (RXPGuides'
-- Forever guides: Horde-12-22_Barrens.lua `step << Druid` .target Bunthen Plainswind .fly Thunder Bluff;
-- Alliance-11-20.lua `step << Druid` .target Silva Fil'naveth .fly Teldrassil).
local ns = __addon_ns
local api = ns.ClientApi
local F = ns.Flights

local KALIMDOR = 1
-- Zone map rects (left, right, top, bottom in world yards) as the classic WorldMapArea table gives them.
local maps = {
  [1450] = { "Moonglade", -1381.25, -3689.583, 8491.666, 6952.083 },
  [1440] = { "Ashenvale", 1700, -4066.667, 4672.917, 829.167 },
  [1456] = { "Thunder Bluff", 516.667, -527.083, -850, -1545.833 },
  [1438] = { "Teldrassil", 3814.583, -1277.083, 11831.25, 8437.5 },
}
api.MapToWorld = function(id, x, y)
  local m = maps[id]
  if not m then return nil end
  return m[2] - (m[2] - m[3]) * x, m[4] - (m[4] - m[5]) * y, KALIMDOR
end
api.MapName = function(id) return maps[id] and maps[id][1] end
local function at(uiMapId, x, y)
  local wx, wy, inst = api.MapToWorld(uiMapId, x / 100, y / 100)
  return { x = wx, y = wy, inst = inst }
end

-- QuestieDB (Tauracle_QuestieDB 1.1.10, Forever): id, name, friendlyToFaction, spawn.
local function row(id, name, friendly, uiMapId, x, y)
  return { id = id, name = name, friendly = friendly, points = { { uiMapId = uiMapId, x = x / 100, y = y / 100 } } }
end
local MOONGLADE = {
  row(12740, "Faustron", "H", 1450, 32.09, 66.61),
  row(10897, "Sindrayl", "A", 1450, 48.10, 67.34),
  row(11798, "Bunthen Plainswind", "AH", 1450, 44.28, 45.87),
  row(11800, "Silva Fil'naveth", "AH", 1450, 44.15, 45.23),
}
local AROUND = {
  row(12616, "Vhulgra", "H", 1440, 73.18, 61.59),
  row(4267, "Daelyshia", "A", 1440, 34.41, 47.99),
  row(2995, "Tal", "H", 1456, 47.00, 49.83),
  row(3838, "Vesprystus", "A", 1438, 58.40, 94.02),
}
local npcs = {}
local function use(...)
  npcs = {}
  for _, list in ipairs({ ... }) do for _, n in ipairs(list) do npcs[#npcs + 1] = n end end
end
-- The faction's taxi names (RestedXP's flight times by faction; Vendor/RestedXP/Travel.lua).
local times = {
  Horde = { ["Nighthaven, Moonglade"] = { ["Thunder Bluff, Mulgore"] = 543 }, ["Splintertree Post, Ashenvale"] = {},
    ["Thunder Bluff, Mulgore"] = {} },
  Alliance = { ["Nighthaven, Moonglade"] = { ["Rut'theran Village, Teldrassil"] = 226 }, ["Astranaar, Ashenvale"] = {},
    ["Rut'theran Village, Teldrassil"] = {} },
}
ns.Sources = { Ask = function(_, port, method, faction)
  if port == "QuestSource" and method == "NpcFlags" then return { value = { FLIGHT_MASTER = 8 } } end
  if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { FLIGHT_MASTER = npcs } } end
  if port == "TravelSource" and method == "FlightTimes" then return { value = times[faction] } end
  return nil
end }
F.ready = true

local faction, class = "Horde", "WARRIOR"
api.PlayerFaction = function() return faction end
api.PlayerClass = function() return class end
-- Masters are read once per faction; a turn through no faction reads them afresh.
local function reread()
  faction = "none"
  F:Masters()
end

local NIGHTHAVEN = at(1450, 52.0, 40.0)
local HOME = { Horde = "Thunder Bluff, Mulgore", Alliance = "Rut'theran Village, Teldrassil" }
local INZONE = { Horde = "Nighthaven, Moonglade", Alliance = "Nighthaven, Moonglade" }
local AWAY = { Horde = "Splintertree Post, Ashenvale", Alliance = "Astranaar, Ashenvale" }

local function sortedNames(list, field)
  local out = {}
  for _, m in ipairs(list) do out[#out + 1] = m[field or "name"] end
  table.sort(out)
  return out
end

local function setup(c)
  reread()
  use(c.absent and {} or MOONGLADE, AROUND)
  local known = { [HOME[c.faction]] = c.home ~= false }
  if c.inzone then known[INZONE[c.faction]] = true end
  if c.away then known[AWAY[c.faction]] = true end
  TauracleCharacter = { flights = { seen = true, known = known } }
  faction, class = c.faction, c.class
end

-- Each row: the player in Nighthaven flying home (Thunder Bluff for the Horde, Rut'theran Village for the Alliance).
-- inzone: knows Nighthaven's path; away: knows the Ashenvale path; home = false: has not learned the home path;
-- absent: Moonglade's flight masters missing from the data. from: the flight master the flight starts at.
local CASES = {
  { faction = "Horde", class = "DRUID", inzone = false, away = true, from = "Bunthen Plainswind" },
  { faction = "Horde", class = "DRUID", inzone = true, away = true, from = "Bunthen Plainswind" },
  { faction = "Horde", class = "DRUID", inzone = false, away = false, from = "Bunthen Plainswind" },
  { faction = "Horde", class = "DRUID", inzone = false, away = true, absent = true, from = "Vhulgra" },
  { faction = "Horde", class = "WARRIOR", inzone = true, away = true, from = "Faustron" },
  { faction = "Horde", class = "WARRIOR", inzone = false, away = true, from = "Vhulgra" },
  { faction = "Horde", class = "WARRIOR", inzone = false, away = false, from = nil },
  { faction = "Horde", class = "SHAMAN", inzone = false, away = true, absent = true, from = "Vhulgra" },
  { faction = "Alliance", class = "DRUID", inzone = false, away = true, from = "Silva Fil'naveth" },
  { faction = "Alliance", class = "DRUID", inzone = true, away = true, from = "Silva Fil'naveth" },
  { faction = "Alliance", class = "DRUID", inzone = false, away = false, from = "Silva Fil'naveth" },
  { faction = "Alliance", class = "DRUID", inzone = false, away = true, absent = true, from = "Daelyshia" },
  { faction = "Alliance", class = "HUNTER", inzone = true, away = true, from = "Sindrayl" },
  { faction = "Alliance", class = "HUNTER", inzone = false, away = true, from = "Daelyshia" },
  { faction = "Alliance", class = "HUNTER", inzone = false, away = false, from = nil },
}

local function label(c)
  return string.format("%s %s, Nighthaven %s, %s %s%s", c.faction, c.class, c.inzone and "known" or "unknown", AWAY[c.faction],
    c.away and "known" or "unknown", c.absent and ", Moonglade's flight masters absent" or "")
end

describe("The flight master a flight home from Nighthaven starts at", function()
  for _, c in ipairs(CASES) do
    it(label(c) .. ": " .. tostring(c.from), function()
      setup(c)
      local m = F:From(NIGHTHAVEN, HOME[c.faction])
      expect(m and m.name).to_equal(c.from)
    end)
  end

  it("is the druid's own even when the home path was never learned: the home flight master is a landing for the druid only", function()
    setup({ faction = "Horde", class = "DRUID", home = false, away = true })
    local druid = sortedNames(F:Landings(KALIMDOR))
    setup({ faction = "Horde", class = "WARRIOR", home = false, away = true })
    local warrior = sortedNames(F:Landings(KALIMDOR))
    expect({ druid, warrior }).to_equal({ { "Tal", "Vhulgra" }, { "Vhulgra" } })
  end)

  it("is never a druid's flight master for another destination", function()
    -- Nighthaven unknown: the nearest flight master with a known path is Thunder Bluff's.
    setup({ faction = "Horde", class = "DRUID", inzone = false, away = true })
    local unknown = F:From(NIGHTHAVEN, "Splintertree Post, Ashenvale").name
    setup({ faction = "Horde", class = "DRUID", inzone = true, away = true })
    local known = F:From(NIGHTHAVEN, "Splintertree Post, Ashenvale").name
    expect({ unknown, known }).to_equal({ "Tal", "Faustron" })
  end)
end)

describe("Moonglade's flight masters for each faction and class", function()
  local ROWS = {
    { faction = "Horde", class = "DRUID", masters = { "Bunthen Plainswind", "Faustron" }, unlearned = { "Faustron" } },
    { faction = "Horde", class = "WARRIOR", masters = { "Faustron" }, unlearned = { "Faustron" } },
    { faction = "Alliance", class = "DRUID", masters = { "Silva Fil'naveth", "Sindrayl" }, unlearned = { "Sindrayl" } },
    { faction = "Alliance", class = "HUNTER", masters = { "Sindrayl" }, unlearned = { "Sindrayl" } },
  }
  for _, r in ipairs(ROWS) do
    it(r.faction .. " " .. r.class .. ": the taxi node's own flight master is Nighthaven's, and the druid's is no path to learn", function()
      setup({ faction = r.faction, class = r.class, inzone = false, away = true })
      local here = {}
      for _, m in ipairs(F:Masters()) do if m.zone == "Moonglade" then here[#here + 1] = m end end
      local nighthaven = {}
      for _, m in ipairs(here) do
        for _, name in ipairs(m.names) do if name == "Nighthaven, Moonglade" then nighthaven[#nighthaven + 1] = m.name end end
      end
      local unlearned = {}
      for _, m in ipairs(F:Unlearned()) do if m.location == "Nighthaven, Moonglade" then unlearned[#unlearned + 1] = m.name end end
      table.sort(unlearned)
      expect({ sortedNames(here), nighthaven, unlearned }).to_equal({ r.masters, r.unlearned, r.unlearned })
    end)
  end
end)

describe("Whether a flight master serves a character", function()
  local ROWS = {
    { 11798, "Horde", "DRUID", true }, { 11798, "Horde", "WARRIOR", false, "class" }, { 11798, "Alliance", "DRUID", false, "faction" },
    { 11800, "Alliance", "DRUID", true }, { 11800, "Alliance", "HUNTER", false, "class" }, { 11800, "Horde", "DRUID", false, "faction" },
    { 12740, "Horde", "WARRIOR", true }, { 12740, "Horde", "DRUID", true },
  }
  for _, r in ipairs(ROWS) do
    it(string.format("%d for a %s %s: %s", r[1], r[2], r[3], tostring(r[4])), function()
      local serves, why = F.Serves(r[1], r[2], r[3])
      expect({ serves, why }).to_equal({ r[4], r[5] })
    end)
  end
end)
