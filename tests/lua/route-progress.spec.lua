-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua

local ns = __addon_ns
local Port = ns.RoutePort

local function context(skipped)
  return { class = "DRUID", race = "Tauren", faction = "Horde", level = 23, game = "FOREVER", variant = "standard", skipped = skipped }
end

-- Quest 100 is in the log, ready to turn in, its objective 1 done; quest 101 is turned in; level 23, 600 of 1000 xp in;
-- the Crossroads and Camp Taurajo flight paths are known. Everything else is open.
local state = {
  Done = function(_, q) return q == 101 end, InLog = function(_, q) return q == 100 end,
  Complete = function(_, q) return q == 100 end, Objective = function(_, q, i) return q == 100 and i == 1 end,
  Level = function() return 23 end, Xp = function() return 600, 1000 end,
  KnowsFlight = function(_, location) return location == "Crossroads" or location == "Camp Taurajo" end,
}

local function step(id, element) return { id = id, elements = { element }, guards = {}, warnings = {} } end
local OPEN = { kind = "accept", questId = 200 }

-- One done element of every counted kind.
local DONE = {
  { "accept", { kind = "accept", questId = 100 } },
  { "turnin", { kind = "turnin", questId = 101 } },
  { "complete", { kind = "complete", questId = 100 } },
  { "complete objective", { kind = "complete", questId = 100, objective = 1 } },
  { "xp level", { kind = "xp", level = 20 } },
  { "xp into level", { kind = "xp", level = 23, xp = 0.5 } },
  { "fp", { kind = "fp", location = "Crossroads" } },
}

describe("Route progress past a done element a later step names again", function()
  for _, case in ipairs(DONE) do
    local name, done = case[1], case[2]
    it(name .. ": a step naming it again does not move the route past the open step before it", function()
      expect(Port.Element(done, context(), state)).to_equal("done")
      local route = { step("first", done), step("open", OPEN), step("again", done) }
      expect(Port.Current(route, context(), state).id).to_equal("open")
    end)
    it(name .. ": a step set aside still names it first", function()
      local route = { step("first", done), step("open", OPEN), step("again", done) }
      expect(Port.Current(route, context({ [Port.Key(route[1])] = true }), state).id).to_equal("open")
    end)
  end

  -- D43: a later done element, whatever its key, never moves the route past a quest the player never took; the later
  -- steps are passed once the walk reaches them.
  local LATER = {
    { "accept then its turn-in", { kind = "accept", questId = 101 }, { kind = "turnin", questId = 101 } },
    { "another objective", { kind = "complete", questId = 100 }, { kind = "complete", questId = 100, objective = 1 } },
    { "a higher level", { kind = "xp", level = 20 }, { kind = "xp", level = 22 } },
    { "the same element filtered out before", { kind = "accept", questId = 100, filter = "Hunter" }, { kind = "accept", questId = 100 } },
  }
  for _, case in ipairs(LATER) do
    local name, first, later = case[1], case[2], case[3]
    it(name .. ": a later done element with another key leaves the route on the untaken earlier quest", function()
      local route = { step("untaken", OPEN), step("first", first), step("later", later), step("next", { kind = "accept", questId = 300 }) }
      expect(Port.Current(route, context(), state).id).to_equal("untaken")
      local skipping = context({ [Port.Key(route[1])] = true })
      skipping.mark = { id = "untaken" }
      expect(Port.Current(route, skipping, state).id).to_equal("next")
    end)
  end

  it("another flight path: later known flight paths leave the route on the untaken earlier quest", function()
    local route = { step("untaken", OPEN), step("first", { kind = "fp", location = "Crossroads" }),
      step("later", { kind = "fp", location = "Camp Taurajo" }), step("next", { kind = "accept", questId = 300 }) }
    expect(Port.Current(route, context(), state).id).to_equal("untaken")
  end)
end)
