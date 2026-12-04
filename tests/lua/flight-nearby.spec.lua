-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua

-- The flight master the step frame names when the player stands near one whose path the character lacks: faction,
-- class-only masters, known paths, the reach, the step shown or a later guide step getting it.
local ns = __addon_ns
local api = ns.ClientApi
local F = ns.Flights

-- Each map's world origin and size in yards (x right, y down), all on continent 1.
local maps = {
  [1441] = { "Thousand Needles", 0, 0, 4400, 2933.33 },
  [1444] = { "Feralas", -10000, 5000, 6950, 4633.33 },
  [1450] = { "Moonglade", 20000, 0, 2308.33, 1539.58 },
}
local function toWorld(uiMapId, x, y)
  local m = maps[uiMapId]
  if not m then return nil end
  return m[2] + m[4] * x, m[3] + m[5] * y, 1
end
local function row(id, name, friendly, uiMapId, x, y)
  return { id = id, name = name, friendly = friendly, points = { { uiMapId = uiMapId, x = x / 100, y = y / 100 } } }
end
local npcs = {
  row(4317, "Nyse", "H", 1441, 45.14, 49.11),
  row(4319, "Thyssiana", "A", 1444, 89.48, 45.85),
  row(11798, "Bunthen Plainswind", "AH", 1450, 44.28, 45.87),
  row(11800, "Silva Fil'naveth", "AH", 1450, 44.15, 45.23),
  row(12740, "Faustron", "H", 1450, 32.09, 66.61),
  row(10897, "Sindrayl", "A", 1450, 48.10, 67.34),
}
local spots = {}
for _, n in ipairs(npcs) do
  local p = n.points[1]
  local x, y = toWorld(p.uiMapId, p.x, p.y)
  spots[n.name] = { x = x, y = y }
end
local times = {
  Horde = { ["Freewind Post, Thousand Needles"] = {}, ["Nighthaven, Moonglade"] = {}, ["Thunder Bluff, Mulgore"] = {} },
  Alliance = { ["Thalanaar, Feralas"] = {}, ["Nighthaven, Moonglade"] = {}, ["Rut'theran Village, Teldrassil"] = {} },
}
ns.Sources = { Ask = function(_, port, method, faction)
  if port == "QuestSource" and method == "NpcFlags" then return { value = { FLIGHT_MASTER = 8 } } end
  if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { FLIGHT_MASTER = npcs } } end
  if port == "TravelSource" and method == "FlightTimes" then return { value = times[faction] } end
  return nil
end }
api.MapToWorld = toWorld
api.MapName = function(id) return maps[id] and maps[id][1] end
F.ready = true

-- The player `d` yards east of flight master `who` (on continent `inst`, 1 unless given).
local function beside(who, d, inst)
  return { x = spots[who].x + d, y = spots[who].y, inst = inst or 1 }
end

-- line: the step frame's line, nil when none shows; why: Flights:Nearby's reason.
local CASES = {
  { name = "Horde, Freewind Post unknown, 35 yd, no step getting it", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    line = "Get the flight path: Nyse, Freewind Post (35 yd)", why = "near" },
  { name = "Horde, at the reach", faction = "Horde", class = "WARRIOR", at = { "Nyse", 150 },
    line = "Get the flight path: Nyse, Freewind Post (150 yd)", why = "near" },
  { name = "Horde, past the reach", faction = "Horde", class = "WARRIOR", at = { "Nyse", 151 }, why = "far" },
  { name = "Horde, Freewind Post known", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    known = { "Freewind Post, Thousand Needles" }, why = "far" },
  { name = "Horde, a step getting another path shown", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    elements = { { kind = "fp", location = "Sun Rock Retreat" } }, line = "Get the flight path: Nyse, Freewind Post (35 yd)", why = "near" },
  { name = "Horde, the guide's own Freewind Post step shown", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    elements = { { kind = "fp", location = "Freewind Post" } }, why = "step" },
  { name = "Horde, the route's inserted Freewind Post step shown", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    elements = { { kind = "fp", location = "Freewind Post, Thousand Needles" } }, why = "step" },
  { name = "Horde, the guide gets Freewind Post two steps on", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    ahead = { "Freewind Post" }, why = "route" },
  { name = "Horde, the guide gets another path further on", faction = "Horde", class = "DRUID", at = { "Nyse", 35 },
    ahead = { "Sun Rock Retreat", "Camp Taurajo" }, line = "Get the flight path: Nyse, Freewind Post (35 yd)", why = "near" },
  { name = "Horde, another continent", faction = "Horde", class = "DRUID", at = { "Nyse", 35, 0 }, why = "none" },
  { name = "Horde, no flight master's map read yet", faction = "Horde", class = "DRUID", at = { "Nyse", 35 }, unread = true, why = "unread" },
  { name = "Alliance beside the Horde's Nyse", faction = "Alliance", class = "DRUID", at = { "Nyse", 35 }, why = "far" },
  { name = "Alliance, Thalanaar unknown", faction = "Alliance", class = "PALADIN", at = { "Thyssiana", 40 },
    line = "Get the flight path: Thyssiana, Thalanaar (40 yd)", why = "near" },
  { name = "Horde beside the Alliance's Thyssiana", faction = "Horde", class = "DRUID", at = { "Thyssiana", 40 }, why = "far" },
  { name = "Horde druid beside Bunthen Plainswind (flies druids, no path to learn)", faction = "Horde", class = "DRUID",
    at = { "Bunthen Plainswind", 5 }, why = "far" },
  { name = "Horde warrior beside Bunthen Plainswind (not his to use)", faction = "Horde", class = "WARRIOR",
    at = { "Bunthen Plainswind", 5 }, why = "far" },
  { name = "Alliance druid beside Silva Fil'naveth", faction = "Alliance", class = "DRUID", at = { "Silva Fil'naveth", 5 }, why = "far" },
  { name = "Horde druid beside Faustron, Nighthaven unknown", faction = "Horde", class = "DRUID", at = { "Faustron", 20 },
    line = "Get the flight path: Faustron, Nighthaven (20 yd)", why = "near" },
  { name = "Alliance druid beside Sindrayl, Nighthaven unknown", faction = "Alliance", class = "DRUID", at = { "Sindrayl", 12 },
    line = "Get the flight path: Sindrayl, Nighthaven (12 yd)", why = "near" },
}

describe("The flight path near the player", function()
  for _, c in ipairs(CASES) do
    it(c.name, function()
      api.PlayerFaction = function() return c.faction end
      api.PlayerClass = function() return c.class end
      local known = {}
      for _, k in ipairs(c.known or {}) do known[k] = true end
      TauracleCharacter = { flights = { seen = not c.unread, known = known } }
      local near, why = F:Nearby(beside(c.at[1], c.at[2], c.at[3]), c.elements or {}, c.ahead)
      expect({ near and F.NearLine(near) or "none", why }).to_equal({ c.line or "none", c.why })
    end)
  end
end)

describe("The nearest of several unlearned flight masters", function()
  local function fm(id, name, town, x) return { id = id, name = name, town = town, location = town .. ", Zone", names = { town .. ", Zone" },
    point = { uiMapId = 1, x = 0, y = 0 }, world = { x = x, y = 0, inst = 1 } } end

  it("is the one named, the farther one left out", function()
    local near, why = F.Nearest({ fm(1, "Far", "Far Post", 120), fm(2, "Close", "Close Post", -60) }, { x = 0, y = 0, inst = 1 }, {})
    expect({ F.NearLine(near), why }).to_equal({ "Get the flight path: Close, Close Post (60 yd)", "near" })
  end)

  it("passes over the one the step shown gets, for the next within reach", function()
    local near, why = F.Nearest({ fm(1, "Far", "Far Post", 120), fm(2, "Close", "Close Post", -60) }, { x = 0, y = 0, inst = 1 },
      { { kind = "fp", location = "Close Post" } })
    expect({ F.NearLine(near), why }).to_equal({ "Get the flight path: Far, Far Post (120 yd)", "near" })
  end)

  it("passes over the one a later guide step gets, for the next within reach", function()
    local near, why = F.Nearest({ fm(1, "Far", "Far Post", 120), fm(2, "Close", "Close Post", -60) }, { x = 0, y = 0, inst = 1 }, {},
      { "Close Post" })
    expect({ F.NearLine(near), why }).to_equal({ "Get the flight path: Far, Far Post (120 yd)", "near" })
  end)

  it("says none with no player position", function()
    local near, why = F.Nearest({ fm(1, "Far", "Far Post", 120) }, nil, {})
    expect({ near, why }).to_equal({ nil, "none" })
  end)
end)
