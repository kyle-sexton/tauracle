-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Sources/Aggregate/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Data.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerFaction = function() return "Horde" end
api.MapPosFromWorld = function() return nil end
local queued = {}
api.After = function(_, fn) queued[#queued + 1] = fn end
local function frame()
  local now = queued
  queued = {}
  for _, fn in ipairs(now) do
    fn()
  end
end

local loads = {}
local addonResult = { true }
local route = {
  guides = {
    {
      name = "1-6 Durotar",
      faction = "Horde",
      variant = "standard",
      steps = {
        {
          elements = {},
          guards = {},
          warnings = {},
          point = { uiMapId = 1411, space = "world", instance = 1, x = 1, y = 1, zx = 0.4, zy = 0.6 },
        },
      },
    },
  },
  rxp = { version = "test" },
}
local aggregate =
  { asOf = "2026-11-19", factions = { Horde = { { name = "10-17 The Barrens", from = 10, to = 17, steps = { {} } } } } }
api.LoadAddOn = function(name)
  loads[#loads + 1] = name
  if addonResult[1] then Tauracle.RouteData:Receive({ route = route, aggregate = aggregate }) end
  return addonResult[1], addonResult[2]
end

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Register(ns.SourceAdapters.Aggregate)
registry:Load()
ns.Sources = registry
local function entries(kind, subject)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind and (subject == nil or e.subject == subject) then out[#out + 1] = e.data end
  end
  return out
end
local redraws = 0
ns.RouteData:OnLoaded(function() redraws = redraws + 1 end)

describe("Route data", function()
  it("is not in memory at load: both route sources are down with route loading", function()
    expect(ns.GeneratedRoute).to_be_nil()
    expect(ns.GeneratedAggregate).to_be_nil()
    expect(registry:Status("RestedXP")).to_equal("down")
    expect(entries("source-status", "RestedXP")[1]).to_equal({ status = "down", detail = "route loading" })
    expect(entries("source-status", "Aggregate")[1]).to_equal({ status = "down", detail = "route loading" })
    expect(ns.RouteData:Loading()).to_equal(true)
  end)

  it(
    "loads only the player's faction's addon, once the player is in the world, and a zone change loads nothing more",
    function()
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, false)
      expect(loads).to_equal({})
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      expect(loads).to_equal({ "Tauracle_RouteHorde" })
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
      expect(loads).to_equal({ "Tauracle_RouteHorde" })
    end
  )

  it("takes the RestedXP route on the next frame and the aggregate on the one after, probing each again", function()
    expect(ns.GeneratedRoute).to_be_nil()
    frame()
    expect(ns.GeneratedRoute).to_equal(route)
    expect(ns.GeneratedAggregate).to_be_nil()
    expect(registry:Status("RestedXP")).to_equal("up")
    expect(registry:Status("Aggregate")).to_equal("down")
    expect(redraws).to_equal(0)
    frame()
    expect(ns.GeneratedAggregate).to_equal(aggregate)
    expect(registry:Status("Aggregate")).to_equal("up")
    expect(ns.RouteData:Loading()).to_equal(false)
    expect(entries("route-data")).to_equal({ { status = "loaded", route = true, aggregate = true } })
    expect(redraws).to_equal(0)
    frame()
    expect(redraws).to_equal(1)
  end)

  it("names the disabled addon and how to fix it when the game will not load it", function()
    ns.GeneratedRoute, ns.GeneratedAggregate = nil, nil
    ns.RouteData.state, ns.RouteData.received = "waiting", nil
    addonResult = { false, "DISABLED" }
    ns.RouteData:Load()
    expect(ns.RouteData:Loading()).to_equal(false)
    expect(entries("route-data")[2]).to_equal({ status = "failed", reason = "DISABLED" })
    local rested = entries("source-status", "RestedXP")
    expect(rested[#rested]).to_equal({
      status = "down",
      detail = "Tauracle_RouteHorde did not load (DISABLED); run node tools/route.mjs and node tools/link.mjs",
    })
    frame()
    expect(redraws).to_equal(2)
  end)
end)
