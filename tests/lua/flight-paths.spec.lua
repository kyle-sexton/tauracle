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

describe("The first read of the flight masters", function()
  it("comes with the route's data, not seconds after the route shows its first step", function()
    api.PlayerFaction = function() return "Alliance" end
    F:Masters()
    api.PlayerFaction = function() return "Horde" end
    F.ready = nil
    expect(#F:Masters()).to_equal(0)
    ns.GeneratedRoute = { guides = {} }
    expect(#F:Masters()).to_equal(2)
    ns.GeneratedRoute, F.ready = nil, true
  end)
end)

describe("A flight through a /reload", function()
  local shown
  ns.FlightTimer = { Start = function(_, flight) shown = flight end, Stop = function() shown = nil end }
  ns.Features = { IsOn = function() return true end }
  api.After = function() end
  local now = 1000
  api.Uptime = function() return now end

  it("is kept for the character, and comes back with its timer when the game loads on the taxi", function()
    TauracleCharacter = { flights = { seen = true, known = {} } }
    F:Start({ to = "Ratchet, The Barrens", from = "Sun Rock Retreat, Stonetalon Mountains", seconds = 181 })
    expect(TauracleCharacter.flights.flying).to_equal({ to = "Ratchet, The Barrens", from = "Sun Rock Retreat, Stonetalon Mountains",
      seconds = 181, started = 1000 })
    -- The /reload: nothing in memory, the saved flight still there, the player still on the taxi 60 seconds on.
    F.flying, shown, now = nil, nil, 1060
    api.OnTaxi = function() return true end
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect(F.flying.started).to_equal(1000)
    expect(shown.to).to_equal("Ratchet, The Barrens")
    -- Landed: the flight is over and forgotten.
    api.OnTaxi = function() return false end
    ns.Events:Dispatch("PLAYER_CONTROL_GAINED")
    expect({ F.flying, shown, TauracleCharacter.flights.flying }).to_equal({ nil, nil, nil })
  end)

  it("is dropped when the game loads off the taxi", function()
    TauracleCharacter = { flights = { flying = { to = "Ratchet, The Barrens", seconds = 181, started = 1 } } }
    api.OnTaxi = function() return false end
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect({ F.flying, TauracleCharacter.flights.flying }).to_equal({ nil, nil })
  end)
end)
