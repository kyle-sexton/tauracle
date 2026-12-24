-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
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
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
TauracleCharacter = { mode = "fast" }
ns.Journal:Init()

local MAP = 1440
api.SubZoneText = function() return "" end
api.MapZone = function(id) return id end
api.MapSize = function() return 1000, 1000 end
api.WorldToMap = function(_, x, y) return x / 1000, y / 1000 end
api.PlayerLevel = function() return 30 end
api.PlayerFaction = function() return "Horde" end
ns.ThreatHolds = {}

local MOBS = {
  { name = "Guard", minLevel = 40, maxLevel = 42, rank = "normal" },
  { name = "Boss", minLevel = 9999, maxLevel = 9999, rank = "elite" },
  { name = "Citizen", minLevel = 2, maxLevel = 56, rank = "normal" },
  { name = "Ogre", minLevel = 31, maxLevel = 32, rank = "elite" },
  { name = "Even", minLevel = 30, maxLevel = 34, rank = "normal" },
  { name = "Friend", minLevel = 60, maxLevel = 60, rank = "normal", react = { Horde = "friendly" } },
  { name = "Roamer", minLevel = 60, maxLevel = 60, rank = "rare" },
}

local trip = 0
local function told(spawns, yards)
  ns.Mobs = {
    Near = function(_, _, x, y, dx, dy)
      local out = {}
      for _, s in ipairs(spawns) do
        if math.abs(s.x - x) <= dx and math.abs(s.y - y) <= dy then out[#out + 1] = s end
      end
      return out
    end,
    Mob = function(_, id)
      local m = MOBS[id]
      m.react = m.react or { Horde = "hostile" }
      return m
    end,
  }
  trip = trip + 1
  api.PlayerWorldPosition = function() return 0, 0, 1 end
  api.PlayerMapId = function() return MAP + trip end
  api.PlayerMapPosition = function() return MAP + trip, 0, 0 end
  return ns.Facade.Route:RoadDanger({ arrow = { instance = 1, x = yards or 800, y = 0 } })
end

local function at(npcId, ...)
  local out = {}
  for i, x in ipairs({ ... }) do
    out[i] = { npcId = npcId, x = x, y = 0 }
  end
  return out
end

describe("The warning for mobs on the line to the arrow", function()
  local CASES = {
    { "names a group five levels up", at(1, 0.4, 0.41), "go round 2 x Guard (level 42) on the line to the arrow" },
    {
      "names a single elite of his level or above",
      at(4, 0.4),
      "go round Ogre (level 32 elite) on the line to the arrow",
    },
    { "says nothing of one normal mob five levels up", at(1, 0.4) },
    { "says nothing of a mob whose level the data does not know", at(2, 0.4, 0.41) },
    { "says nothing of a mob recorded from below his level", at(3, 0.4, 0.41) },
    { "says nothing of mobs near his level", at(5, 0.4, 0.41) },
    { "says nothing of mobs that are not hostile", at(6, 0.4, 0.41) },
    { "says nothing of a rare", at(7, 0.4, 0.41) },
    { "says nothing of mobs past the arrow", at(1, 0.9, 0.91) },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function() expect(told(c[2]) or "none").to_equal(c[3] or "none") end)
  end

  it(
    "leaves out what stands at the arrow: the step's own target",
    function() expect(told(at(4, 0.8), 800)).to_be_nil() end
  )

  it("is drawn again when he walks up to it and when he has passed it, the arrow unmoved", function()
    local Route, drawn = ns.Facade.Route, 0
    told(at(1, 2.4, 2.41), 3000)
    local x, plan = 0, { key = "step", arrow = { instance = 1, x = 3000, y = 0 } }
    api.PlayerWorldPosition = function() return x, 0, 1 end
    api.MapSize = function() return 1000, 1000 end
    local toMap, guide, death, nearby, draw = api.WorldToMap, Route.Guide, Route.Death, Route.NearbyFlight, Route.Draw
    api.WorldToMap = function(_, wx) return wx / 4000, 0 end
    ns.Mobs.Near = function(_, _, mx) return math.abs(mx * 4000 - 2400) < 40 and at(1, 0.4, 0.41) or {} end
    Route.Guide, Route.Death, Route.NearbyFlight =
      function() return plan end, function() end, function() return false end
    Route.Draw = function(self, _, p)
      drawn, self.guideKey, self.drawnRoad = drawn + 1, p.key, self:RoadDanger(p)
    end
    Route.current = { value = {} }
    local counts = {}
    for i, walked in ipairs({ 0, 500, 1200, 1300, 2600 }) do
      x = walked
      Route:Follow()
      counts[i] = drawn
    end
    Route.Guide, Route.Death, Route.NearbyFlight, Route.Draw, Route.current, api.WorldToMap =
      guide, death, nearby, draw, nil, toMap
    expect(counts).to_equal({ 1, 1, 2, 2, 3 })
  end)

  it("says nothing on a walk shorter than 150 yards", function() expect(told(at(1, 0.05, 0.06), 140)).to_be_nil() end)
end)
