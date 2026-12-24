-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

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

local ABOVE = { [2] = "open", [3] = "open", [4] = "red", [10] = "red" }

describe("Route red accepts (D51)", function()
  for above, want in pairs(ABOVE) do
    local q = 27 + above
    local levels = { [q] = q }

    it("an accept " .. above .. " above, not in the log: " .. want, function()
      local status, why = Port.Element(el("accept", q), ctx, stateWith(levels, {}, {}))
      expect({ status or "nil", why or "nil" }).to_equal(want == "red" and { "nil", "red" } or { "open", "nil" })
    end)

    it(
      "an accept " .. above .. " above, already in the log: done, never red",
      function() expect(Port.Element(el("accept", q), ctx, stateWith(levels, { [q] = true }, {}))).to_equal("done") end
    )

    it("the objectives and turn-in " .. above .. " above, in the log: open", function()
      expect(Port.Element(el("complete", q), ctx, stateWith(levels, { [q] = true }, {}))).to_equal("open")
      expect(Port.Element(el("turnin", q), ctx, stateWith(levels, { [q] = true }, { [q] = true }))).to_equal("open")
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

  it(
    "keeps an accept of unknown level",
    function() expect(Port.Element(el("accept", 99), ctx, stateWith({}, {}, {}))).to_equal("open") end
  )

  it("never applies without a QuestLevel on the state", function()
    local st = stateWith({ [37] = 37 }, {}, {})
    st.QuestLevel = nil
    expect(Port.Element(el("accept", 37), ctx, st)).to_equal("open")
  end)

  local steps = {
    step("mark", { el("accept", 23) }),
    step("sovik", { el("accept", 35) }),
    step("green", { el("accept", 22) }),
    step("yellow", { el("accept", 30) }),
  }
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

  local function passed(list, st, c)
    local first = Port.Upcoming(list, c or ctx, st, 1)[1]
    return Port.Passed(list, first.start, first.position, c or ctx, st)
  end

  it("names the red accepts a walk passed", function()
    local st = stateWith(levels, {}, {})
    st.Done = function(_, q) return q == 23 end
    expect(passed(steps, st)).to_equal({ [35] = true })
    st.Done = function(_, q) return q == 23 or q == 35 end
    expect(passed(steps, st)).to_equal({})
  end)

  it(
    "names a follow-up too, whichever guard on the quest before it hides its step, but none another guard or its filter leaves out",
    function()
      local function guarded(id, q, guards, filter)
        local s = step(id, { el("accept", q) })
        s.guards, s.filter = guards, filter
        return s
      end
      local walk = {
        step("red", { el("accept", 35) }),
        guarded("complete", 101, { { kind = "isQuestComplete", questId = 35 } }),
        guarded("on", 102, { { kind = "isOnQuest", questIds = { 35 } } }),
        guarded("done", 103, { { kind = "isQuestTurnedIn", questId = 35 } }),
        guarded("any", 104, { { kind = "anyTurnedIn", questIds = { 35, 36 } } }),
        step("open", { el("accept", 105) }),
        guarded("level", 106, { { kind = "isOnQuest", questId = 35 }, { kind = "minlevel", level = 40 } }),
        guarded("orc", 107, { { kind = "isOnQuest", questId = 35 } }, "Orc"),
        guarded("free", 108, { { kind = "isOnQuest", questId = 35 } }),
        guarded("other", 109, {}),
        step("here", { el("accept", 22) }),
        step("after", { el("accept", 110) }),
      }
      local st = stateWith({ [35] = 35, [22] = 22 }, {}, {})
      st.Waits = function(_, q)
        if q == 109 then return { took = 35 } end
        return q > 100 and q ~= 108 and { needs = 35 } or nil
      end
      expect(passed(walk, st)).to_equal({
        [35] = true,
        [101] = "waits",
        [102] = "waits",
        [103] = "waits",
        [104] = "waits",
        [105] = "waits",
      })
    end
  )

  it("gives a passed red accept back at the quest's level - 3, unless it was taken or done since", function()
    local st = stateWith({ [35] = 35, [40] = 40 }, {}, {}, 31)
    expect(Port.RedBack({ [35] = true, [40] = true }, st)).to_equal({})
    st.level = 32
    expect(Port.RedBack({ [35] = true, [40] = true }, st)).to_equal({ 35 })
    st.InLog = function(_, q) return q == 35 end
    expect(Port.RedBack({ [35] = true }, st)).to_equal({})
  end)

  it("gives no passed red accept back while it waits on a prerequisite or after the player abandoned it", function()
    local st = stateWith({ [35] = 35, [36] = 36 }, {}, {}, 33)
    expect(Port.RedBack({ [35] = true, [36] = true }, st)).to_equal({ 35, 36 })
    st.Waits = function(_, q) return q == 36 and { needs = 35 } or nil end
    expect(Port.RedBack({ [35] = true, [36] = true }, st)).to_equal({ 35 })
    st.Abandoned = function(_, q) return q == 35 end
    expect(Port.RedBack({ [35] = true, [36] = true }, st)).to_equal({})
  end)

  it("gives no passed accept back while the game's pull there is too dangerous for the player", function()
    local st = stateWith({ [35] = 35 }, {}, {}, 33)
    st.Held = function(_, q) return q == 35 end
    expect(Port.RedBack({ [35] = true }, st)).to_equal({})
  end)

  describe("an accept below the level its giver asks for (quest level 10, required level 10)", function()
    local function young(level)
      local st = stateWith({ [6341] = 10, [23] = 5 }, {}, {}, level)
      st.RequiredLevel = function(_, q) return q == 6341 and 10 or nil end
      return st
    end
    local walk = { step("giver", { el("accept", 6341) }), step("next", { el("accept", 23) }) }

    it("is red at 7 though within 3 levels, so the walk passes it and keeps it to come back to", function()
      local st = young(7)
      local status, why = Port.Element(el("accept", 6341), ctx, st)
      expect(status).to_be_nil()
      expect(why).to_equal("red")
      local first = Port.Upcoming(walk, ctx, st, 1)[1]
      expect(first.step.id).to_equal("next")
      expect(passed(walk, st)).to_equal({ [6341] = true })
    end)

    it("stays passed at 9 and comes back at 10, when the giver offers it", function()
      expect(Port.RedBack({ [6341] = true }, young(9))).to_equal({})
      expect(Port.RedBack({ [6341] = true }, young(10))).to_equal({ 6341 })
      expect(Port.Element(el("accept", 6341), ctx, young(10))).to_equal("open")
    end)
  end)

  local function detour(_, w) return w and w.d or math.huge end
  local function input(red, extra)
    local t = { detour = detour, player = {}, step = {}, red = red, quests = {} }
    for k, v in pairs(extra or {}) do
      t[k] = v
    end
    return t
  end
  local sovik =
    { questId = 2842, questName = "Sovik", world = { d = 300 }, point = { uiMapId = 1 }, zone = "Orgrimmar" }
  local far = { questId = 2843, questName = "Far", world = { d = 2000 }, point = { uiMapId = 2 }, zone = "Stonetalon" }

  it("offers a red accept that came back as an accept stop within 400 yards of the walk", function()
    local offered, _, later = Port.Priority(input({ sovik, far }))
    expect(offered.id).to_equal("tauracle:red:2842")
    expect(offered.elements).to_equal({ { kind = "accept", questId = 2842 } })
    expect(later.text).to_equal("Later: pick up Far (Stonetalon)")
    expect(later.title).to_equal("Quest, later")
  end)

  it("puts one further off on the Later: line, never as a stop", function()
    local offered, _, later = Port.Priority(input({ far }))
    expect(offered).to_be_nil()
    expect(later.questId).to_equal(2843)
    expect(later.point).to_equal({ uiMapId = 2 })
  end)

  it(
    "offers it though the guide names the quest further on (only for its turn-in)",
    function() expect(Port.Priority(input({ sovik }, { named = { [2842] = true } })).id).to_equal("tauracle:red:2842") end
  )

  it("keeps the Later: line for a class quest left for later", function()
    local quest = {
      spellId = 1,
      name = "Cure",
      key = false,
      questId = 6128,
      kind = "accept",
      questName = "Gathering the Cure",
      world = { d = 5000 },
      town = "Moonglade",
    }
    local _, _, later = Port.Priority(input({ far }, { classQuests = "way", quests = { quest } }))
    expect(later.questId).to_equal(6128)
  end)

  it("keeps a red quest's turn-in step on the walk when the quest is in the log", function()
    local st = stateWith({ [35] = 35 }, { [35] = true }, { [35] = true })
    local walk = { step("take", { el("accept", 35) }), step("hand", { el("turnin", 35) }) }
    local upcoming = Port.Upcoming(walk, ctx, st, 2)
    expect(upcoming[1].step.id).to_equal("hand")
  end)
end)
