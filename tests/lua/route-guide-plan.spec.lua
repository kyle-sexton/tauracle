-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local Guide = ns.RouteGuide
api.MapZone = function(id) return id end

local w = function(x, y, inst) return { x = x, y = y, inst = inst } end
local names = { [1] = "Zone One", [2] = "Zone Two", [3] = "Zone Three" }
local crossings = {
  { a = 1, b = 2, world = w(100, 0, 1) },
  { a = 2, b = 3, world = w(200, 0, 1) },
  { a = 7, b = 8, world = w(5, 5, 1) },
}
local ports = {
  { name = "Far Dock", kind = "boat", to = { "Landing" }, world = w(900, 0, 1) },
  { name = "Near Dock", kind = "zeppelin", to = { "Landing" }, world = w(50, 0, 1) },
  { name = "Landing", kind = "zeppelin", to = { "Near Dock", "Far Dock" }, world = w(0, 0, 0) },
}
local function plan(overrides)
  local input = {
    step = { uiMapId = 3, x = 0.5, y = 0.5 },
    target = w(300, 0, 1),
    player = w(0, 0, 1),
    zone = 3,
    targetZone = 3,
    sub = "Field",
    ports = ports,
    crossings = crossings,
    zoneName = function(id) return names[id] end,
  }
  for k, v in pairs(overrides or {}) do
    input[k] = v
  end
  return Guide.Plan(input)
end

describe("The route arrow's target", function()
  it("is the dock with the least walking when the step is on another continent", function()
    local p = plan({ target = w(10, 10, 0) })
    expect({ p.kind, p.text }).to_equal({ "dock", "Take the zeppelin at Near Dock to Landing" })
    expect(p.arrow).to_equal({ instance = 1, x = 50, y = 0 })
  end)

  it("is the first zone crossing on the fewest-zones walk to the step's zone", function()
    local p = plan({ zone = 1 })
    expect({ p.kind, p.text }).to_equal({ "crossing", "Walk into Zone Two, then Zone Three" })
    expect(p.arrow).to_equal({ instance = 1, x = 100, y = 0 })
    expect(plan({ zone = 2 }).text).to_equal("Walk into Zone Three")
    expect(plan({ zone = 1 }).into).to_equal("Zone Two")
  end)

  it(
    "moves on to the next crossing, then the step, once the player stands at a crossing, before the zone changes",
    function()
      local p = plan({ zone = 1, player = w(95, 0, 1) })
      expect({ p.kind, p.text, p.into, p.arrow }).to_equal({
        "crossing",
        "Walk into Zone Three",
        "Zone Three",
        { instance = 1, x = 200, y = 0 },
      })
      p = plan({ zone = 2, player = w(205, 0, 1) })
      expect({ p.kind, p.arrow }).to_equal({ "step", { uiMapId = 3, x = 0.5, y = 0.5 } })
    end
  )

  it("names each zone of the walk, up to three, and counts the rest after the first", function()
    local chain = {}
    for i = 1, 4 do
      chain[i] = { a = i, b = i + 1, world = w(i * 100, 0, 1) }
    end
    local named = function(id) return "Z" .. id end
    expect(plan({ zone = 1, targetZone = 4, crossings = chain, zoneName = named }).text).to_equal(
      "Walk into Z2, then Z3, then Z4"
    )
    expect(plan({ zone = 1, targetZone = 5, crossings = chain, zoneName = named }).text).to_equal(
      "Walk into Z2 (3 more zones after it)"
    )
    expect(plan({ zone = 1, targetZone = 3, crossings = chain, zoneName = function() return nil end }).text).to_equal(
      "Walk into the next zone (1 more zone after it)"
    )
  end)

  it("is the step itself when no crossing joins the two zones", function()
    local p = plan({ zone = 9 })
    expect({ p.kind, p.arrow }).to_equal({ "step", { uiMapId = 3, x = 0.5, y = 0.5 } })
  end)

  it("is a cave's entrance while the player is not in the cave the step's spot is in, then the step", function()
    local cave = { spot = { x = 300, y = 0, inst = 1, sub = "Fake Cave" }, entrance = w(250, 5, 1) }
    local p = plan(cave)
    expect({ p.kind, p.text, p.arrow }).to_equal({
      "cave",
      "Enter Fake Cave here first",
      { instance = 1, x = 250, y = 5 },
    })
    cave.sub = "Fake Cave"
    expect(plan(cave).kind).to_equal("step")
    expect(plan({ spot = { x = 1, y = 1, inst = 1, sub = "Crossroads" }, entrance = w(2, 2, 1) }).kind).to_equal("step")
  end)

  it("is the learned spot for a step with no place of its own", function()
    local p = plan({ step = false, target = w(300, 0, 1), spot = { x = 300, y = 0, inst = 1 } })
    expect({ p.kind, p.arrow }).to_equal({ "step", { instance = 1, x = 300, y = 0 } })
  end)
end)

describe("The yards walked between two places", function()
  it("go through each zone crossing on the way, else straight", function()
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 1, w(300, 0, 1), 3)).to_equal(300)
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 1, w(0, 100, 1), 2)).to_equal(100 + math.sqrt(20000))
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 2, w(0, 100, 1), 2)).to_equal(100)
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 9, w(0, 100, 1), 2)).to_equal(100)
  end)
end)

describe("Where the arrow aims inside a step", function()
  local function at(x, y)
    return { point = { uiMapId = 1413, x = x / 1000, y = y / 1000 }, world = w(x, y, 1), name = "Razormane Stalker" }
  end

  it("is the NPC's nearest spawn, or the nearest point of the path it walks", function()
    local a = Guide.Aim({ kind = "npc", places = { at(500, 0), at(100, 0) }, player = w(0, 0, 1) })
    expect({ a.mode, a.point.x }).to_equal({ "npc", 0.1 })
    a = Guide.Aim({ kind = "npc", path = true, places = { at(300, 0), at(320, 0), at(340, 0) }, player = w(330, 0, 1) })
    expect({ a.mode, a.point.x }).to_equal({ "path", 0.32 })
  end)

  it(
    "is the nearest spawn still needed, then leads on beyond the one in front of a player with no enemy targeted",
    function()
      local places = { at(20, 0), at(90, 0), at(300, 0) }
      local a = Guide.Aim({ kind = "area", places = places, player = w(500, 0, 1) })
      expect({ a.mode, a.point.x, a.area }).to_equal({ "spawn", 0.3, false })
      a = Guide.Aim({ kind = "area", places = places, player = w(0, 0, 1) })
      expect({ a.point.x, a.area, a.name }).to_equal({ 0.09, true, "Razormane Stalker" })
      a = Guide.Aim({ kind = "area", places = places, player = w(0, 0, 1), hostile = true })
      expect({ a.point.x, a.area }).to_equal({ 0.02, true })
    end
  )

  it(
    "leads on only to a spawn in the zone of the one the player stands in, and takes the guide's zone over a city map above it",
    function()
      local function in_(zone, x)
        local p = at(x, 0)
        p.zone, p.point.uiMapId = zone, zone
        return p
      end
      local a = Guide.Aim({ kind = "area", places = { in_(1458, 10), in_(1453, 9000) }, player = w(0, 0, 1) })
      expect({ a.point.uiMapId, a.area }).to_equal({ 1458, true })
      a = Guide.Aim({ kind = "area", places = { in_(1458, 10), in_(1453, 9000), in_(1458, 600) }, player = w(0, 0, 1) })
      expect(a.point.x).to_equal(0.6)
      a = Guide.Aim({
        kind = "area",
        zone = 1420,
        places = { in_(1458, 300), in_(1420, 320), in_(1420, 900) },
        player = w(0, 0, 1),
      })
      expect({ a.point.uiMapId, a.point.x }).to_equal({ 1420, 0.32 })
      a = Guide.Aim({ kind = "npc", zone = 1420, places = { in_(1458, 300), in_(1420, 400) }, player = w(0, 0, 1) })
      expect(a.point.uiMapId).to_equal(1458)
    end
  )

  it("takes any place when the player's position is unknown or on another continent", function()
    expect(Guide.Aim({ kind = "npc", places = { at(5, 5) } }).point.x).to_equal(0.005)
    expect(Guide.Aim({ kind = "npc", places = { at(5, 5) }, player = w(0, 0, 0) }).point.x).to_equal(0.005)
  end)

  local function walk(...)
    local line = {}
    for i, xy in ipairs({ ... }) do
      line[i] = {
        point = { uiMapId = 1413, x = xy[1] / 1000, y = xy[2] / 1000 },
        world = w(xy[1], xy[2], 1),
        name = "Gann Stonespire",
      }
    end
    return { line }
  end
  local four = walk({ 0, 0 }, { 30, 0 }, { 60, 0 }, { 90, 0 })
  local function yardsTo(a, x, y) return math.sqrt((a.point.x * 1000 - x) ^ 2 + (a.point.y * 1000 - y) ^ 2) end

  it(
    "follows a patrol path point by point once the player reaches it, never aiming at the ground under the player",
    function()
      local trail, seen = nil, {}
      for x = -60, 70, 2 do
        local a = Guide.Aim({ kind = "npc", places = four[1], lines = four, player = w(x, 3, 1), trail = trail })
        trail = a.trail
        if a.mode == "trail" then expect(yardsTo(a, x, 3) > Guide.LOOP_RADIUS).to_equal(true) end
        local label = a.mode .. ":" .. a.at
        if seen[#seen] ~= label then seen[#seen + 1] = label end
      end
      expect(seen).to_equal({ "path:1", "trail:2", "trail:3", "trail:4" })
    end
  )

  it("walks back from the end of an open path, wraps a closed one, and lets go once the player leaves it", function()
    local a = Guide.Aim({ kind = "npc", lines = four, player = w(85, 0, 1), trail = { line = 1, at = 4, dir = 1 } })
    expect({ a.mode, a.at, a.trail.dir }).to_equal({ "trail", 3, -1 })
    local ring = walk({ 0, 0 }, { 40, 0 }, { 40, 40 }, { 0, 10 })
    a = Guide.Aim({ kind = "npc", lines = ring, player = w(0, 12, 1), trail = { line = 1, at = 4, dir = 1 } })
    expect({ a.mode, a.at }).to_equal({ "trail", 2 })
    a = Guide.Aim({ kind = "npc", lines = four, player = w(30, 100, 1), trail = { line = 1, at = 3, dir = 1 } })
    expect({ a.mode, a.at, a.trail }).to_equal({ "path", 2, nil })
  end)

  it("stops advancing while the patrolling NPC is in sight", function()
    local a = Guide.Aim({
      kind = "npc",
      lines = four,
      player = w(28, 0, 1),
      trail = { line = 1, at = 2, dir = 1 },
      sight = true,
    })
    expect({ a.mode, a.at, a.trail.at }).to_equal({ "sight", 2, 2 })
    expect(Guide.Aim({ kind = "npc", lines = four, player = w(-60, 0, 1), sight = true }).mode).to_equal("sight")
  end)

  it("walks the guide's waypoints with no places, looping back to the first for an area", function()
    local loop = { at(0, 0), at(100, 0), at(200, 0) }
    local a = Guide.Aim({ loop = loop, at = 1, player = w(500, 0, 1) })
    expect({ a.mode, a.at, a.count }).to_equal({ "loop", 1, 3 })
    expect(Guide.Aim({ loop = loop, at = 1, player = w(5, 0, 1) }).at).to_equal(2)
    expect(Guide.Aim({ loop = loop, at = 3, player = w(200, 5, 1) }).at).to_equal(3)
    expect(Guide.Aim({ loop = loop, at = 3, player = w(200, 5, 1), wrap = true }).at).to_equal(1)
    expect(Guide.Aim({ loop = { at(0, 0) } })).to_be_nil()
    expect(Guide.Aim({})).to_be_nil()
  end)
end)
