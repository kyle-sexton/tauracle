-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua

local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 23, game = "FOREVER" }

-- done/log: quest ids turned in and in the log; waits: quest id -> why it cannot be taken yet (state:Waits).
local function stateWith(done, log, waits)
  return {
    Done = function(_, q) return done[q] == true end, InLog = function(_, q) return log[q] == true end,
    Complete = function() return false end, Objective = function() return false end,
    Level = function() return 23 end, Xp = function() return 0, 1000 end,
    Waits = waits and function(_, q) return waits[q] end or nil,
  }
end

local function step(id, elements) return { id = id, elements = elements, guards = {}, warnings = {} } end
local function accept(q) return { kind = "accept", questId = q } end
local function turnin(q) return { kind = "turnin", questId = q } end

local function ids(items)
  local out = {}
  for i, item in ipairs(items) do out[i] = item.step.id end
  return out
end

describe("Route steps the player cannot do yet", function()
  -- The Barrens playtest: Mangletooth's step asks for Betrayal from Within (879, needs 5052 first) and Weapons of
  -- Choice (893, already in the log); the next step accepts 1153.
  local steps = { step("start", { accept(10) }), step("mangletooth", { accept(879), accept(893) }), step("next", { accept(1153) }) }

  it("counts an accept done when the quest is in the log or turned in", function()
    local st = stateWith({ [10] = true }, { [893] = true }, {})
    expect(Port.Element(accept(893), ctx, st)).to_equal("done")
    expect(Port.Element(accept(10), ctx, st)).to_equal("done")
    expect(Port.Element(accept(879), ctx, st)).to_equal("open")
  end)

  it("moves past a step whose quests are all taken or not available yet, carrying what is not available", function()
    local st = stateWith({ [10] = true }, { [893] = true }, { [879] = { needs = 5052 } })
    expect(Port.Element(accept(879), ctx, st)).to_equal("unavailable")
    local upcoming = Port.Upcoming(steps, ctx, st, 2)
    expect(ids(upcoming)).to_equal({ "next" })
    expect(#upcoming[1].passed).to_equal(1)
    expect(upcoming[1].passed[1].questId).to_equal(879)
    local current, position, passed = Port.Current(steps, ctx, st)
    expect(current.id).to_equal("next")
    expect(position).to_equal(3)
    expect(passed[1].questId).to_equal(879)
  end)

  it("keeps a step that still has an open quest beside one not available yet", function()
    local st = stateWith({ [10] = true }, {}, { [879] = { needs = 5052 } })
    expect(Port.Current(steps, ctx, st).id).to_equal("mangletooth")
  end)

  it("opens the accept again once the state says the quest can be taken", function()
    local waits = { [879] = { needs = 5052 } }
    local st = stateWith({ [10] = true }, { [893] = true }, waits)
    expect(Port.Current(steps, ctx, st).id).to_equal("next")
    waits[879] = nil
    expect(Port.Current(steps, ctx, st).id).to_equal("mangletooth")
  end)

  it("never blocks on a turn-in of a quest never taken, and counts a turned-in one done", function()
    local st = stateWith({ [10] = true, [5] = true }, {}, {})
    expect(Port.Element(turnin(4), ctx, st)).to_be_nil()
    expect(Port.Element(turnin(5), ctx, st)).to_equal("done")
    local route = { step("start", { accept(10) }), step("hand-in", { turnin(4), turnin(5) }), step("next", { accept(1153) }) }
    expect(Port.Current(route, ctx, st).id).to_equal("next")
  end)

  it("moves a skip on exactly one step, never back to an earlier quest the player never took", function()
    -- The Barrens playtest: Lesh's accept (494, Hillsbrad) sits early in the guide, untaken; skipping Mangletooth's step
    -- (its Weapons of Choice already in the log) sent the route back to Lesh instead of on to Gann.
    local route = { step("lesh", { accept(494) }), step("mangletooth", { accept(879), accept(893) }), step("gann", { accept(843) }) }
    -- D43: walked from the start, the untaken Lesh holds the route; the saved mark at Mangletooth keeps it there.
    local st = stateWith({}, { [893] = true }, {})
    expect(Port.Current(route, ctx, st).id).to_equal("lesh")
    local marked = { class = "DRUID", race = "Tauren", faction = "Horde", level = 23, game = "FOREVER", mark = { id = "mangletooth" } }
    expect(Port.Current(route, marked, st).id).to_equal("mangletooth")
    local skipping = { class = "DRUID", race = "Tauren", faction = "Horde", level = 23, game = "FOREVER", skipped = { ["879:a"] = true },
      mark = { id = "mangletooth" } }
    expect(Port.Current(route, skipping, st).id).to_equal("gann")
  end)

  it("treats every accept as available for a state that cannot tell", function()
    local st = stateWith({ [10] = true }, { [893] = true })
    expect(Port.Current(steps, ctx, st).id).to_equal("mangletooth")
    expect(Port.Upcoming(steps, ctx, st, 1)[1].passed).to_equal({})
  end)
end)
