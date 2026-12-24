-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

-- A flight path learned before the guide's own `.fp` step (the step frame's nudge near its flight master, or the
-- route's "fp on the way" stop) completes that step only: every open step before it stays on the route.
local ns = __addon_ns
local Port = ns.RoutePort

local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 26, game = "FOREVER", variant = "standard" }
local function stateWith(done)
  return {
    Done = function(_, q) return done[q] == true end,
    InLog = function() return false end,
    Complete = function() return false end,
    Objective = function() return false end,
    Level = function() return 26 end,
    Xp = function() return 0, 1000 end,
    KnowsFlight = function(_, location) return location == "Freewind Post" end,
  }
end

local function route(before)
  local steps = {}
  for i = 1, before do
    steps[i] = { id = "quest" .. i, elements = { { kind = "accept", questId = 500 + i } }, guards = {}, warnings = {} }
  end
  steps[#steps + 1] =
    { id = "fp", elements = { { kind = "fp", location = "Freewind Post" } }, guards = {}, warnings = {} }
  steps[#steps + 1] = { id = "after", elements = { { kind = "accept", questId = 600 } }, guards = {}, warnings = {} }
  return steps
end

local function ids(items)
  local out = {}
  for i, item in ipairs(items) do
    out[i] = item.step.id
  end
  return out
end

describe("A flight path learned before its guide step", function()
  for _, before in ipairs({ 1, 5, 20 }) do
    it(
      before .. " steps before it: the route stays on the first open step and passes only the flight path step",
      function()
        local steps = route(before)
        expect(Port.Current(steps, ctx, stateWith({})).id).to_equal("quest1")
        local want = {}
        for i = 1, before do
          want[i] = "quest" .. i
        end
        want[#want + 1] = "after"
        expect(ids(Port.Upcoming(steps, ctx, stateWith({}), before + 2))).to_equal(want)
      end
    )
  end

  it("a quest step between it and the step the player is on stays open once the first is done", function()
    expect(Port.Current(route(5), ctx, stateWith({ [501] = true })).id).to_equal("quest2")
    expect(Port.Current(route(1), ctx, stateWith({ [501] = true })).id).to_equal("after")
  end)
end)
