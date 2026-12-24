-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 12, game = "FOREVER" }

local function stateWith(done, bound)
  return {
    Done = function(_, q) return done[q] == true end,
    InLog = function() return false end,
    Complete = function() return false end,
    Objective = function() return false end,
    Level = function() return 12 end,
    Xp = function() return 0, 1000 end,
    Bound = bound and function(_, areaId) return bound[areaId] end or nil,
  }
end

local function step(id, elements, extra)
  local s = { id = id, elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end
local function accept(q) return { kind = "accept", questId = q } end

local function ids(window)
  local out = {}
  for i, item in ipairs(window) do
    out[i] = item.step.id .. ":" .. item.part
  end
  return out
end

describe("The route window", function()
  local steps = {
    step("a", { accept(10) }),
    step("fly", { { kind = "fly", location = "Crossroads" } }),
    step("home", { { kind = "home" } }),
    step("b", { accept(11) }),
    step("use", { { kind = "use", itemId = 6948 } }),
    step("c", { accept(12) }),
    step("d", { accept(13) }),
  }

  it(
    "holds the current step with the hint steps just before it, then the next step with the hints between, in route order",
    function()
      expect(ids(Port.Window(steps, ctx, stateWith({ [10] = true })))).to_equal({
        "fly:1",
        "home:1",
        "b:1",
        "use:2",
        "c:2",
      })
    end
  )

  it(
    "never reaches back past a step with quest progress",
    function()
      expect(ids(Port.Window(steps, ctx, stateWith({ [10] = true, [11] = true })))).to_equal({ "use:1", "c:1", "d:2" })
    end
  )

  it("keeps an earlier #completewith step until its labeled step, and drops it after", function()
    local labeled = {
      step("a", { accept(10) }),
      step("fly", { { kind = "fly", location = "Crossroads" } }, { completewith = "Turnins" }),
      step("b", { accept(11) }),
      step("c", { accept(12) }, { label = "Turnins" }),
      step("d", { accept(13) }),
    }
    expect(ids(Port.Window(labeled, ctx, stateWith({ [10] = true, [11] = true })))).to_equal({ "fly:1", "c:1", "d:2" })
    expect(ids(Port.Window(labeled, ctx, stateWith({ [10] = true, [11] = true, [12] = true })))).to_equal({ "d:1" })
  end)

  it("leaves out hint steps whose filter does not apply, and is empty once the route is done", function()
    local filtered = { step("fly", { { kind = "fly" } }, { filter = "Orc" }), step("b", { accept(11) }) }
    expect(ids(Port.Window(filtered, ctx, stateWith({})))).to_equal({ "b:1" })
    expect(ids(Port.Window(filtered, ctx, stateWith({ [11] = true })))).to_equal({})
  end)
end)

describe("The bind location guard", function()
  local home = step("home", { accept(20) })
  home.guards = { { kind = "bindlocation", areaId = 380 } }
  local away = step("away", { accept(21) })
  away.guards = { { kind = "bindlocation", areaId = 380, reverse = true } }

  it("skips a step once the hearth is bound at its area, and a reversed one until it is", function()
    expect(Port.Applies(home, ctx, stateWith({}, { [380] = false }))).to_equal(true)
    expect(Port.Applies(home, ctx, stateWith({}, { [380] = true }))).to_equal(false)
    expect(Port.Applies(away, ctx, stateWith({}, { [380] = false }))).to_equal(false)
    expect(Port.Applies(away, ctx, stateWith({}, { [380] = true }))).to_equal(true)
  end)

  it("keeps the step when the bind location cannot be read", function()
    expect(Port.Applies(home, ctx, stateWith({}))).to_equal(true)
    expect(Port.Applies(home, ctx, stateWith({}, {}))).to_equal(true)
  end)
end)
