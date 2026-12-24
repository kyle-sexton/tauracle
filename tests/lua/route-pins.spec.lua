-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Pins.lua

local ns = __addon_ns
local api = ns.ClientApi
api.InCombat = function() return false end
api.Library = function() return nil end
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
api.Now = function() return 1 end
TauracleJournal = nil
ns.Journal:Init()
local P = ns.RoutePins
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 10, game = "FOREVER" }
local provenance = { sourceId = "RestedXP", trust = "verified" }
local function convert(_, x, y, uiMapId)
  return uiMapId == 1432 and x / 10000 or nil, uiMapId == 1432 and y / 10000 or nil
end

local step = {
  text = "Run along the lake",
  point = { uiMapId = 1432, zx = 0.3, zy = 0.4, space = "map" },
  points = {
    { uiMapId = 1432, instance = 0, x = 3001, y = 4002, space = "world" },
    { uiMapId = 1432, zx = 0.6, zy = 0.7, space = "map" },
  },
  pins = {
    { uiMapId = 1432, x = 0.8, y = 0.2, label = "Tornado" },
    { uiMapId = 1432, x = 0.1, y = 0.1, label = "Orc only", filter = "Orc" },
  },
  lines = {
    { uiMapId = 1432, points = { { 0.1, 0.2 }, { 0.3, 0.4 }, { 0.5, 0.4 } } },
    { uiMapId = 1432, instance = 0, space = "world", points = { { 1000, 2000 }, { 3000, 2000 } } },
    { uiMapId = 1432, points = { { 0.9, 0.9 }, { 0.8, 0.8 } }, filter = "Orc" },
  },
}

describe("The route step on the map", function()
  it("marks each waypoint once, numbered in the guide's order, and the guide's own marks that apply", function()
    local pins = P.For(step, ctx, convert, provenance)
    local seen = {}
    for i, pin in ipairs(pins) do
      seen[i] = { pin.key, pin.point.x, pin.point.y, pin.label, pin.lines[2][1], pin.minimap }
    end
    expect(seen).to_equal({
      { "route:1", 0.3, 0.4, "1", "Run along the lake", true },
      { "route:2", 0.6, 0.7, "3", "Run along the lake", true },
      { "route:3", 0.8, 0.2, "", "Tornado", true },
    })
    expect(pins[1].lines[1][1]).to_equal("Route step (1)")
    expect(pins[1].provenance).to_equal(provenance)
  end)

  it("draws the guide's paths that apply, a world path converted to the map", function()
    local _, lines = P.For(step, ctx, convert, provenance)
    expect(lines).to_equal({
      { uiMapId = 1432, points = { { 0.1, 0.2 }, { 0.3, 0.4 }, { 0.5, 0.4 } } },
      { uiMapId = 1432, points = { { 0.1, 0.2 }, { 0.3, 0.2 } } },
    })
  end)

  it("marks a step with one place with an unnumbered pin and draws nothing for it", function()
    local pins, lines = P.For(
      { text = "Talk to Grull", point = { uiMapId = 1412, zx = 0.45, zy = 0.77, space = "map" } },
      ctx,
      convert,
      provenance
    )
    expect({ #pins, pins[1].label, #lines }).to_equal({ 1, "", 0 })
  end)

  it("marks an inserted training stop at its trainer as any step, spread to the zone and continent maps", function()
    local stop = {
      id = "tauracle:train:3034",
      index = 0,
      variant = "inserted",
      text = "Train at Sheal Runetotem",
      reason = "Train: Ferocious Bite (key for your plan), 38s 70c",
      point = { uiMapId = 1456, zx = 0.771, zy = 0.27 },
    }
    local pins = P.For(stop, ctx, convert, provenance)
    expect({ #pins, pins[1].point, pins[1].spread, pins[1].lines[2][1] }).to_equal({
      1,
      { uiMapId = 1456, x = 0.771, y = 0.27 },
      true,
      "Train at Sheal Runetotem",
    })
    local quest = P.For(
      { variant = "inserted", reason = "Class quest: Cat Form", point = { uiMapId = 1450, zx = 0.4, zy = 0.5 } },
      ctx,
      convert,
      provenance
    )
    expect(quest[1].lines[2][1]).to_equal("Class quest: Cat Form")
  end)

  it("cuts each line into segments on the map the world map shows, and none on another map", function()
    local layers = { route = { { uiMapId = 1432, points = { { 0.1, 0.2 }, { 0.3, 0.4 }, { 0.5, 0.4 } } } } }
    expect(ns.MapPins.Segments(layers, 1432)).to_equal({ { 0.1, 0.2, 0.3, 0.4 }, { 0.3, 0.4, 0.5, 0.4 } })
    expect(ns.MapPins.Segments(layers, 1412)).to_equal({})
    expect(ns.MapPins.Segments(layers, nil)).to_equal({})
  end)
end)

describe("The route layer", function()
  local drawn, segments = {}, nil
  ns.MapPins.renderer = {
    Clear = function(_, layer) drawn[layer] = {} end,
    Draw = function(_, layer, pin) table.insert(drawn[layer], pin.key) end,
    Highlight = function() end,
    DrawLines = function(_, s) segments = s end,
  }
  api.MapPosFromWorld = convert
  api.WatchWorldMap = function(fn) fn(1432) end
  local current = { value = step, provenance = provenance }
  ns.Facade:Register(
    "Route",
    { Current = function() return current end, Context = function() return ctx end, OnStep = function() end }
  )

  it("follows the current step on the maps and clears with no step or with the switch off", function()
    P:Refresh()
    expect(drawn.route).to_equal({ "route:1", "route:2", "route:3" })
    expect(#segments).to_equal(3)
    ns.Settings:Set("routePins", false)
    expect(drawn.route).to_equal({})
    expect(segments).to_equal({})
    ns.Settings:Set("routePins", true)
    current = nil
    P:Refresh()
    expect(drawn.route).to_equal({})
  end)

  it("marks the class quest left for later, and clears it with none left or the switch off", function()
    local later = {
      questId = 1688,
      questName = "Surena Caledon",
      zone = "Stormwind City",
      point = { uiMapId = 1453, x = 0.3, y = 0.7 },
      more = 0,
      text = "Later: class quest Surena Caledon (Stormwind City)",
    }
    current = { value = step, provenance = provenance, later = later }
    P:Refresh()
    expect(drawn.route).to_equal({ "route:1", "route:2", "route:3" })
    expect(drawn["route:later"]).to_equal({ "route-later:1688" })
    ns.Settings:Set("routePins", false)
    expect(drawn["route:later"]).to_equal({})
    ns.Settings:Set("routePins", true)
    current = { value = step, provenance = provenance }
    P:Refresh()
    expect(drawn["route:later"]).to_equal({})
    expect(P.Later({ questId = 1, questName = "Q", more = 0, text = "Later: class quest Q" })).to_equal({})
    current = nil
    P:Refresh()
  end)
end)
