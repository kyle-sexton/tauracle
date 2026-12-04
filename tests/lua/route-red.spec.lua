-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua

-- D51: the walk passes an accept of a quest more than 3 levels above the player (red), keeps every other accept, and
-- never passes a quest already in the log. The player is level 27 throughout unless a case says otherwise.
local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 27, game = "FOREVER" }

local function stateWith(levels, log, complete, level)
  local s = { level = level or 27 }
  s.Done = function() return false end
  s.InLog = function(_, q) return log[q] == true end
  s.Complete = function(_, q) return complete[q] == true end
  s.Objective = function() return false end
  s.Level = function(self) return self.level end
  s.Xp = function() return 0, 1000 end
  s.QuestLevel = function(_, q) return levels[q] end
  return s
end

local function step(id, elements) return { id = id, elements = elements, guards = {}, warnings = {} } end
local function el(kind, q) return { kind = kind, questId = q } end

-- quest id = 27 + how far above the player it is (+2 -> 29, +3 -> 30, +4 -> 31, +10 -> 37).
local ABOVE = { [2] = "open", [3] = "open", [4] = "red", [10] = "red" }

describe("Route red accepts (D51)", function()
  for above, want in pairs(ABOVE) do
    local q = 27 + above
    local levels = { [q] = q }

    it("an accept " .. above .. " above, not in the log: " .. want, function()
      local status, why = Port.Element(el("accept", q), ctx, stateWith(levels, {}, {}))
      if want == "red" then
        expect(status).to_be_nil()
        expect(why).to_equal("red")
      else
        expect(status).to_equal("open")
      end
    end)

    it("an accept " .. above .. " above, already in the log: done, never red", function()
      expect(Port.Element(el("accept", q), ctx, stateWith(levels, { [q] = true }, {}))).to_equal("done")
    end)

    it("the objectives and turn-in " .. above .. " above, in the log: open", function()
      local st = stateWith(levels, { [q] = true }, {})
      expect(Port.Element(el("complete", q), ctx, st)).to_equal("open")
      expect(Port.Element(el("turnin", q), ctx, st)).to_equal("open")
    end)

    it("the objectives and turn-in " .. above .. " above, not in the log: not counted", function()
      local st = stateWith(levels, {}, {})
      local cs, cwhy = Port.Element(el("complete", q), ctx, st)
      local ts, twhy = Port.Element(el("turnin", q), ctx, st)
      expect(cs).to_be_nil()
      expect(cwhy).to_be_nil()
      expect(ts).to_be_nil()
      expect(twhy).to_be_nil()
    end)
  end

  it("keeps an accept of unknown level", function()
    expect(Port.Element(el("accept", 99), ctx, stateWith({}, {}, {}))).to_equal("open")
  end)

  it("never applies without a QuestLevel on the state", function()
    local st = stateWith({ [37] = 37 }, {}, {})
    st.QuestLevel = nil
    expect(Port.Element(el("accept", 37), ctx, st)).to_equal("open")
  end)

  local steps = { step("mark", { el("accept", 23) }), step("sovik", { el("accept", 35) }), step("green", { el("accept", 22) }),
    step("yellow", { el("accept", 30) }) }
  local levels = { [23] = 23, [35] = 35, [22] = 22, [30] = 30 }

  it("walks past a step of red accepts to the next step, keeping green and yellow ones, and says why", function()
    local st = stateWith(levels, {}, {})
    st.Done = function(_, q) return q == 23 end
    local upcoming = Port.Upcoming(steps, ctx, st, 3)
    expect(upcoming[1].step.id).to_equal("green")
    expect(upcoming[2].step.id).to_equal("yellow")
    expect(#upcoming).to_equal(2)
    expect(upcoming[1].skipped[1].id).to_equal("sovik")
    expect(upcoming[1].skipped[1].why).to_equal("red")
  end)

  it("brings a red accept back once the player reaches its level - 3", function()
    local st = stateWith(levels, {}, {}, 31)
    st.Done = function(_, q) return q == 23 end
    expect(Port.Upcoming(steps, ctx, st, 1)[1].step.id).to_equal("green")
    st.level = 32
    expect(Port.Upcoming(steps, ctx, st, 1)[1].step.id).to_equal("sovik")
  end)

  it("keeps the mark at the first red step passed, so the walk from the mark brings it back at level - 3", function()
    local st = stateWith(levels, {}, {})
    st.Done = function(_, q) return q == 23 or q == 22 end
    local mctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 27, game = "FOREVER", mark = { id = "mark" } }
    local first = Port.Upcoming(steps, mctx, st, 1)[1]
    expect(first.step.id).to_equal("yellow")
    local at = Port.MarkAt(first.position, first.skipped)
    expect(steps[at].id).to_equal("sovik")
    mctx.mark = { id = steps[at].id }
    first = Port.Upcoming(steps, mctx, st, 1)[1]
    expect(first.step.id).to_equal("yellow")
    expect(steps[Port.MarkAt(first.position, first.skipped)].id).to_equal("sovik")
    st.level = 32
    expect(Port.Upcoming(steps, mctx, st, 1)[1].step.id).to_equal("sovik")
  end)

  it("saves the mark at the shown step when nothing red was passed", function()
    local st = stateWith(levels, {}, {})
    st.Done = function(_, q) return q == 23 end
    local mctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 27, game = "FOREVER", mark = { id = "green" } }
    local first = Port.Upcoming(steps, mctx, st, 1)[1]
    expect(Port.MarkAt(first.position, first.skipped)).to_equal(3)
  end)

  it("keeps a red quest's turn-in step on the walk when the quest is in the log", function()
    local st = stateWith({ [35] = 35 }, { [35] = true }, {})
    local walk = { step("take", { el("accept", 35) }), step("hand", { el("turnin", 35) }) }
    local upcoming = Port.Upcoming(walk, ctx, st, 2)
    expect(upcoming[1].step.id).to_equal("hand")
  end)
end)
