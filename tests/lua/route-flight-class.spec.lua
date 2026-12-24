-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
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
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

-- The travel leg from Nighthaven, Moonglade, home to Thunder Bluff (Horde) or Rut'theran Village (Alliance), on
-- QuestieDB's flight masters: the reported case is a Horde druid in Nighthaven sent to Vhulgra, Splintertree Post, 5575
-- yards off, past Bunthen Plainswind, who flies druids to Thunder Bluff with no path to learn.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local F = ns.Flights

local KALIMDOR = 1
local maps = {
  [1450] = { "Moonglade", -1381.25, -3689.583, 8491.666, 6952.083 },
  [1440] = { "Ashenvale", 1700, -4066.667, 4672.917, 829.167 },
  [1456] = { "Thunder Bluff", 516.667, -527.083, -850, -1545.833 },
  [1438] = { "Teldrassil", 3814.583, -1277.083, 11831.25, 8437.5 },
}
local function toWorld(uiMapId, x, y)
  local m = maps[uiMapId]
  if not m then return nil end
  return m[2] - (m[2] - m[3]) * x, m[4] - (m[4] - m[5]) * y, KALIMDOR
end
local function at(uiMapId, x, y)
  local wx, wy, inst = toWorld(uiMapId, x / 100, y / 100)
  return { x = wx, y = wy, inst = inst }
end

local function row(id, name, friendly, uiMapId, x, y)
  return { id = id, name = name, friendly = friendly, points = { { uiMapId = uiMapId, x = x / 100, y = y / 100 } } }
end
local npcs = {
  row(12740, "Faustron", "H", 1450, 32.09, 66.61),
  row(10897, "Sindrayl", "A", 1450, 48.10, 67.34),
  row(11798, "Bunthen Plainswind", "AH", 1450, 44.28, 45.87),
  row(11800, "Silva Fil'naveth", "AH", 1450, 44.15, 45.23),
  row(12616, "Vhulgra", "H", 1440, 73.18, 61.59),
  row(4267, "Daelyshia", "A", 1440, 34.41, 47.99),
  row(2995, "Tal", "H", 1456, 47.00, 49.83),
  row(3838, "Vesprystus", "A", 1438, 58.40, 94.02),
}
local times = {
  Horde = {
    ["Nighthaven, Moonglade"] = { ["Thunder Bluff, Mulgore"] = 543 },
    ["Splintertree Post, Ashenvale"] = {},
    ["Thunder Bluff, Mulgore"] = {},
  },
  Alliance = {
    ["Nighthaven, Moonglade"] = { ["Rut'theran Village, Teldrassil"] = 226 },
    ["Astranaar, Ashenvale"] = {},
    ["Rut'theran Village, Teldrassil"] = {},
  },
}
ns.Sources = {
  Ask = function(_, port, method, faction)
    if port == "QuestSource" and method == "NpcFlags" then return { value = { FLIGHT_MASTER = 8 } } end
    if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { FLIGHT_MASTER = npcs } } end
    if port == "TravelSource" and method == "FlightTimes" then return { value = times[faction] } end
    if port == "SpotSource" and method == "Crossings" then return { value = {} } end
    if port == "SpotSource" then return { value = {} } end
    return nil
  end,
  Answers = function() return {} end,
}
F.ready = true

local route = ns.Facade.Route
local player
local faction, class = "Horde", "DRUID"
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return 1450 end
api.MapToWorld = toWorld
api.MapZone = function(id) return id end
api.MapName = function(id) return maps[id] and maps[id][1] end
api.SubZoneText = function() return "" end
api.OnTaxi = function() return false end
api.PlayerClass, api.PlayerRaceFile, api.PlayerFaction =
  function() return class end, function() return "Tauren" end, function() return faction end
api.PlayerGender, api.Locale, api.PlayerLevel =
  function() return "MALE" end, function() return "enUS" end, function() return 26 end
api.PlayerMapPosition, api.MapPosFromWorld = function() return nil end, function() return nil end

local HOME = {
  Horde = { name = "Thunder Bluff, Mulgore", step = { 1456, 60.0, 50.0 } },
  Alliance = { name = "Rut'theran Village, Teldrassil", step = { 1438, 55.0, 90.0 } },
}
local AWAY = { Horde = "Splintertree Post, Ashenvale", Alliance = "Astranaar, Ashenvale" }

local function guide(c)
  faction, class = c.faction, c.class
  local known = { [HOME[c.faction].name] = true }
  if c.inzone then known["Nighthaven, Moonglade"] = true end
  if c.away then known[AWAY[c.faction]] = true end
  TauracleCharacter = { flights = { seen = true, known = known } }
  player = at(1450, 52.0, 40.0)
  local s = HOME[c.faction].step
  return route:Guide({
    id = "tauracle:turnin:98362",
    variant = "inserted",
    elements = {},
    point = { uiMapId = s[1], zx = s[2] / 100, zy = s[3] / 100 },
  })
end

local CASES = {
  {
    faction = "Horde",
    class = "DRUID",
    inzone = false,
    away = true,
    text = "Fly to Thunder Bluff from Bunthen Plainswind, Moonglade",
    masters = "Bunthen Plainswind=chosen; Tal=slower; Vhulgra=slower; Faustron=unlearned; Silva Fil'naveth=faction",
  },
  {
    faction = "Horde",
    class = "DRUID",
    inzone = true,
    away = true,
    text = "Fly to Thunder Bluff from Bunthen Plainswind, Moonglade",
  },
  {
    faction = "Horde",
    class = "WARRIOR",
    inzone = true,
    away = true,
    text = "Fly to Thunder Bluff from Faustron, Nighthaven",
    masters = "Faustron=chosen; Tal=slower; Vhulgra=slower; Bunthen Plainswind=class; Silva Fil'naveth=faction",
  },
  {
    faction = "Horde",
    class = "WARRIOR",
    inzone = false,
    away = true,
    text = "Fly to Thunder Bluff from Vhulgra, Splintertree Post",
  },
  {
    faction = "Alliance",
    class = "DRUID",
    inzone = false,
    away = true,
    text = "Fly to Rut'theran Village from Silva Fil'naveth, Moonglade",
    masters = "Silva Fil'naveth=chosen; Daelyshia=slower; Vesprystus=slower; Sindrayl=unlearned; Bunthen Plainswind=faction",
  },
  {
    faction = "Alliance",
    class = "HUNTER",
    inzone = true,
    away = true,
    text = "Fly to Rut'theran Village from Sindrayl, Nighthaven",
  },
  {
    faction = "Alliance",
    class = "HUNTER",
    inzone = false,
    away = true,
    text = nil,
    masters = "Daelyshia=slower; Vesprystus=slower; Sindrayl=unlearned; Silva Fil'naveth=class; Bunthen Plainswind=faction",
  },
}

describe("The travel leg home from Nighthaven", function()
  for _, c in ipairs(CASES) do
    it(
      string.format("%s %s, Nighthaven %s: %s", c.faction, c.class, c.inzone and "known" or "unknown", tostring(c.text)),
      function()
        local p = guide(c)
        local flight = p and p.kind == "flight" and p.text or nil
        expect(flight).to_equal(c.text)
        if c.masters then expect(route.flightChoice.masters).to_equal(c.masters) end
      end
    )
  end

  it("points the arrow at Bunthen Plainswind's spot for the Horde druid", function()
    local p = guide({ faction = "Horde", class = "DRUID", inzone = false, away = true })
    local b = at(1450, 44.28, 45.87)
    expect({ p.to, p.arrow.x, p.arrow.y }).to_equal({ "Thunder Bluff, Mulgore", b.x, b.y })
  end)
end)
