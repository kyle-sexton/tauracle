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
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua
-- loads: addon/Tauracle/Features/Route/Pace.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

-- Whether a far step is flown or walked, on real places: zone map rects as the classic WorldMapArea table gives them
-- (left, right, top, bottom in world yards; approximate, the game's C_Map supplies them at run time), flight masters at
-- their QuestieDB spawns, and the zone crossings of Sources/NextStep/Data.lua (area ids turned into uiMapIds as
-- Tauracle_Data's zone table does).
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local F = ns.Flights

local KALIMDOR, EASTERN = 1, 0
local maps = {
  [1413] = { "The Barrens", 2622.917, -7510.417, 1612.5, -5143.75, KALIMDOR },
  [1412] = { "Mulgore", 2047.917, -3089.583, -272.917, -3697.917, KALIMDOR },
  [1442] = { "Stonetalon Mountains", 3245.833, -1637.5, 2916.667, -339.583, KALIMDOR },
  [1456] = { "Thunder Bluff", 516.667, -527.083, -850, -1545.833, KALIMDOR },
  [1429] = { "Elwynn Forest", 1535.417, -1935.417, -7939.583, -10254.167, EASTERN },
  [1436] = { "Westfall", 3016.667, -483.333, -9400, -11733.333, EASTERN },
  [1431] = { "Duskwood", 833.333, -1866.667, -9716.667, -11516.667, EASTERN },
  [1433] = { "Redridge Mountains", -1570.833, -3741.667, -8347.917, -9795.833, EASTERN },
  [1453] = { "Stormwind City", 1722.917, -14.583, -7995.833, -9154.167, EASTERN },
}
local function toWorld(uiMapId, x, y)
  local m = maps[uiMapId]
  if not m then return nil end
  return m[2] - (m[2] - m[3]) * x, m[4] - (m[4] - m[5]) * y, m[6]
end
local function at(uiMapId, x, y)
  local wx, wy, inst = toWorld(uiMapId, x / 100, y / 100)
  return { x = wx, y = wy, inst = inst }
end

-- Data.lua's crossings: { a = 17, b = 215, x = 69, y = 60, zone = 215 } and the rest, by uiMapId.
local crossings = {
  { a = 1413, b = 1412, point = { uiMapId = 1412, x = 0.69, y = 0.60 } },
  { a = 1412, b = 1456, point = { uiMapId = 1412, x = 0.355, y = 0.305 } },
  { a = 1413, b = 1442, point = { uiMapId = 1413, x = 0.35, y = 0.275 } },
  { a = 1429, b = 1436, point = { uiMapId = 1436, x = 0.61, y = 0.15 } },
  { a = 1429, b = 1431, point = { uiMapId = 1431, x = 0.21, y = 0.25 } },
  { a = 1436, b = 1431, point = { uiMapId = 1431, x = 0.08, y = 0.47 } },
  { a = 1433, b = 1429, point = { uiMapId = 1429, x = 0.15, y = 0.70 } },
  { a = 1453, b = 1429, point = { uiMapId = 1429, x = 0.32, y = 0.495 } },
}

local times = {}
ns.Sources = { Ask = function(_, port, method)
  if port == "SpotSource" and method == "Crossings" then return { value = crossings } end
  if port == "SpotSource" then return { value = {} } end
  if port == "TravelSource" and method == "FlightTimes" then return { value = times } end
  return nil
end, Answers = function() return {} end }

local function master(id, name, names, uiMapId, x, y)
  return { id = id, name = name, zone = maps[uiMapId][1], names = names, point = { uiMapId = uiMapId, x = x / 100, y = y / 100 },
    world = at(uiMapId, x, y) }
end
local masters = {
  -- Devrak may be any of The Barrens' three until the player opens his map.
  master(3615, "Devrak", { "Camp Taurajo, The Barrens", "Crossroads, The Barrens", "Ratchet, The Barrens" }, 1413, 51.5, 30.3),
  master(10378, "Omusa Thunderhorn", { "Camp Taurajo, The Barrens" }, 1413, 44.4, 59.2),
  master(2995, "Tal", { "Thunder Bluff, Mulgore" }, 1456, 47.0, 49.6),
  master(523, "Thor", { "Sentinel Hill, Westfall" }, 1436, 56.6, 52.6),
  master(931, "Ariena Stormfeather", { "Lakeshire, Redridge" }, 1433, 30.6, 59.4),
  master(352, "Dungar Longdrink", { "Stormwind, Elwynn" }, 1453, 66.2, 62.4),
}
F.Masters = function() return masters end

local route = ns.Facade.Route
local player, mapId = nil, nil
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return mapId end
api.MapToWorld = toWorld
api.MapZone = function(id) return id end
api.MapName = function(id) return maps[id] and maps[id][1] end
api.SubZoneText = function() return "" end
api.OnTaxi = function() return false end
api.PlayerClass, api.PlayerRaceFile, api.PlayerFaction = function() return "WARRIOR" end, function() return "Orc" end, function() return "Horde" end
api.PlayerGender, api.Locale, api.PlayerLevel = function() return "MALE" end, function() return "enUS" end, function() return 20 end
api.Now, api.InInstance, api.KnownSpell = function() return 1 end, function() return false end, function() return false end
api.PlayerMapPosition, api.MapPosFromWorld = function() return nil end, function() return nil end

local function guide(uiMapId, x, y)
  return route:Guide({ id = "tauracle:turnin:1483", variant = "inserted", elements = {}, point = { uiMapId = uiMapId, zx = x / 100, zy = y / 100 } })
end

describe("A far step, flown or walked by the zones between", function()
  it("walks from the Crossroads to Ziz Fizziks in Stonetalon, never flying to Thunder Bluff past a border with no road", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Camp Taurajo, The Barrens"] = true, ["Crossroads, The Barrens"] = true,
      ["Ratchet, The Barrens"] = true, ["Thunder Bluff, Mulgore"] = true } } }
    player, mapId = at(1413, 51.6, 30.4), 1413
    local p = guide(1442, 59.0, 62.6)
    expect({ p.kind, p.text }).to_equal({ "crossing", "Walk into Stonetalon Mountains (the stop is at Stonetalon Mountains 59.0, 62.6)" })
    -- Once Devrak's map has been read his time is the data's (the journal's flight took 181 of an expected 182 seconds).
    masters[1].names = { "Crossroads, The Barrens" }
    times["Crossroads, The Barrens"] = { ["Thunder Bluff, Mulgore"] = 182 }
    expect(guide(1442, 59.0, 62.6).kind).to_equal("crossing")
  end)

  it("plans from the flight master a taxi lands at, never from the player's place in the air", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Crossroads, The Barrens"] = true, ["Thunder Bluff, Mulgore"] = true } } }
    masters[1].names = { "Camp Taurajo, The Barrens", "Crossroads, The Barrens", "Ratchet, The Barrens" }
    api.OnTaxi = function() return true end
    -- Over The Barrens on the way from the Crossroads to Thunder Bluff.
    player, mapId = at(1413, 45.0, 45.0), 1413
    F.flying = { to = "Thunder Bluff, Mulgore", from = "Crossroads, The Barrens", seconds = 182 }
    local p = guide(1442, 59.0, 62.6)
    local landing = { p.kind, p.text }
    -- With no flight timer running the landing is unknown: the step's own place, with no travel leg.
    F.flying = nil
    p = guide(1442, 59.0, 62.6)
    local unknown = { p.kind, p.text }
    api.OnTaxi = function() return false end
    expect(landing).to_equal({ "crossing",
      "Walk into Mulgore, then The Barrens, then Stonetalon Mountains (the stop is at Stonetalon Mountains 59.0, 62.6)" })
    expect(unknown).to_equal({ "step", nil })
  end)

  it("walks a Westfall player into Duskwood rather than fly to Lakeshire across the mountains", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Sentinel Hill, Westfall"] = true, ["Lakeshire, Redridge"] = true,
      ["Stormwind, Elwynn"] = true } } }
    player, mapId = at(1436, 56.0, 49.0), 1436
    local p = guide(1431, 85.0, 30.0)
    expect({ p.kind, p.text }).to_equal({ "crossing", "Walk into Duskwood (the stop is at Duskwood 85.0, 30.0)" })
  end)

  it("still flies from Sentinel Hill to Lakeshire when the walk goes the long way round through Elwynn", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Sentinel Hill, Westfall"] = true, ["Lakeshire, Redridge"] = true,
      ["Stormwind, Elwynn"] = true } } }
    player, mapId = at(1436, 56.0, 49.0), 1436
    local p = guide(1433, 30.0, 44.0)
    expect({ p.kind, p.text, p.to }).to_equal({ "flight", "Fly to Lakeshire from Thor, Sentinel Hill", "Lakeshire, Redridge" })
  end)

  it("rides to Lakeshire once the character's mount beats the flight, and flies again from indoors or with no mount", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Sentinel Hill, Westfall"] = true, ["Lakeshire, Redridge"] = true,
      ["Stormwind, Elwynn"] = true } } }
    player, mapId = at(1436, 56.0, 49.0), 1436
    times["Sentinel Hill, Westfall"] = { ["Lakeshire, Redridge"] = 400 }
    local now, rank, owned, inside = 1000, 0, {}, false
    local saved = { api.Now, api.SkillRank, api.KnownMounts, api.InInstance }
    api.Now = function() return now end
    api.SkillRank = function(line) return line == 762 and rank or nil end
    api.KnownMounts = function() return owned end
    api.InInstance = function() return inside end
    local function kind() now = now + 60 return guide(1433, 30.0, 44.0).kind end
    local foot = kind()
    rank, owned = 150, { { type = 454 } }
    local ridden = kind()
    inside = true
    local instanced = kind()
    inside, rank = false, 0
    local untrained = kind()
    api.Now, api.SkillRank, api.KnownMounts, api.InInstance = saved[1], saved[2], saved[3], saved[4]
    times["Sentinel Hill, Westfall"] = nil
    expect({ foot, ridden, instanced, untrained }).to_equal({ "flight", "crossing", "flight", "flight" })
  end)

  it("looks for a flight past a longer walk when the character rides", function()
    TauracleCharacter = { flights = { seen = true, known = { ["Crossroads, The Barrens"] = true, ["Ratchet, The Barrens"] = true } } }
    local names = masters[1].names
    masters[1].names = { "Crossroads, The Barrens" }
    masters[#masters + 1] = master(1, "Beside", { "Ratchet, The Barrens" }, 1413, 60.9, 30.4)
    times["Crossroads, The Barrens"] = { ["Ratchet, The Barrens"] = 10 }
    player, mapId = at(1413, 51.6, 30.4), 1413
    local now, owned = 5000, {}
    local saved = { api.Now, api.SkillRank, api.KnownMounts }
    api.Now = function() return now end
    api.SkillRank = function() return 75 end
    api.KnownMounts = function() return owned end
    local foot = guide(1413, 60.9, 30.4).kind
    now, owned = now + 60, { { type = 453 } }
    local ridden = guide(1413, 60.9, 30.4).kind
    api.Now, api.SkillRank, api.KnownMounts = saved[1], saved[2], saved[3]
    masters[#masters], masters[1].names, times["Crossroads, The Barrens"] = nil, names, nil
    expect({ foot, ridden }).to_equal({ "flight", "step" })
  end)
end)
