-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua

-- The flight paths the character lacks, for the route's "Get the flight path" step: the faction's flight masters
-- (QuestieDB's flight master flag, friendlyToFaction) whose paths the character does not know.
local ns = __addon_ns
local api = ns.ClientApi
local F = ns.Flights

local npcs = {
  { id = 4312, name = "Tharm", friendly = "H", points = { { uiMapId = 1442, x = 0.453, y = 0.598 } } },
  { id = 4407, name = "Teloren", friendly = "A", points = { { uiMapId = 1442, x = 0.364, y = 0.072 } } },
  { id = 3615, name = "Devrak", friendly = "H", points = { { uiMapId = 1413, x = 0.515, y = 0.303 } } },
}
-- The taxi names are the faction's own (TravelSource FlightTimes by faction).
local times = { Horde = { ["Sun Rock Retreat, Stonetalon Mountains"] = {}, ["Crossroads, The Barrens"] = {} },
  Alliance = { ["Stonetalon Peak, Stonetalon Mountains"] = {} } }
ns.Sources = { Ask = function(_, port, method, faction)
  if port == "QuestSource" and method == "NpcFlags" then return { value = { FLIGHT_MASTER = 8192 } } end
  if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { FLIGHT_MASTER = npcs } } end
  if port == "TravelSource" and method == "FlightTimes" then return { value = times[faction] } end
  return nil
end }
local names = { [1442] = "Stonetalon Mountains", [1413] = "The Barrens" }
api.MapToWorld = function(id, x, y) return x * 1000, y * 1000 + id, 1 end
api.MapName = function(id) return names[id] end
F.ready = true

local function ids(list)
  local out = {}
  for i, m in ipairs(list) do out[i] = m.id .. ":" .. m.town .. ":" .. m.location end
  return out
end

describe("Flight paths the character lacks", function()
  it("are the faction's flight masters whose path the character does not know, for the Horde", function()
    api.PlayerFaction = function() return "Horde" end
    TauracleCharacter = { flights = { seen = true, known = { ["Crossroads, The Barrens"] = true } } }
    expect(ids(F:Unlearned())).to_equal({ "4312:Sun Rock Retreat:Sun Rock Retreat, Stonetalon Mountains" })
  end)

  it("and for the Alliance, the same way", function()
    api.PlayerFaction = function() return "Alliance" end
    TauracleCharacter = { flights = { seen = true, known = {} } }
    expect(ids(F:Unlearned())).to_equal({ "4407:Stonetalon Peak:Stonetalon Peak, Stonetalon Mountains" })
  end)

  it("leave out one the guide's own flight path step names, and say none before any flight master's map was read", function()
    api.PlayerFaction = function() return "Horde" end
    TauracleCharacter = { flights = { seen = true, known = { ["Crossroads, The Barrens"] = true } } }
    expect(F:Unlearned({ "Sun Rock Retreat" })).to_equal({})
    TauracleCharacter = { flights = { known = {} } }
    expect(F:Unlearned()).to_equal({})
  end)
end)
