-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua

local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER" }
local HELD, SAFE, GREY_BY_THEN, FOR_GOOD = 1131, 1132, 1104, 5147
local LEVEL = { [HELD] = 30, [GREY_BY_THEN] = 30, [FOR_GOOD] = 29 }

local function stateWith(log, complete, held)
  local s = {}
  s.Done = function() return false end
  s.InLog = function(_, q) return log[q] == true end
  s.Complete = function(_, q) return complete[q] == true end
  s.Objective = function() return false end
  s.Objectives = function() return 1 end
  s.Level = function() return 28 end
  s.Xp = function() return 0, 1000 end
  s.Held = function(_, q) return held[q] end
  s.GreyAt = function(_, q, level) return LEVEL[q] ~= nil and LEVEL[q] < level - 7 end
  return s
end

local function el(kind, q) return { kind = kind, questId = q } end

describe("A quest the threat check holds (Survival Threat.Quest)", function()
  local CASES = {
    { "its objectives, in the log, unfinished: left as threat", el("complete", HELD), { [HELD] = true }, {}, nil, "threat" },
    { "its turn-in, not ready: left as threat", el("turnin", HELD), { [HELD] = true }, {}, nil, "threat" },
    { "its turn-in once finished: open", el("turnin", HELD), { [HELD] = true }, { [HELD] = true }, "open", nil },
    { "its accept, held until before it turns grey: open (taking it costs nothing)", el("accept", HELD), {}, {}, "open", nil },
    { "its accept, held until it is grey: left as threat", el("accept", GREY_BY_THEN), {}, {}, nil, "threat" },
    { "its accept, held with no level that frees it: left as threat", el("accept", FOR_GOOD), {}, {}, nil, "threat" },
    { "a quest not held: its objectives open", el("complete", SAFE), { [SAFE] = true }, {}, "open", nil },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local status, why = Port.Element(c[2], ctx, stateWith(c[3], c[4], { [HELD] = 32, [GREY_BY_THEN] = 38, [FOR_GOOD] = true }))
      expect({ status or "nil", why or "nil" }).to_equal({ c[5] or "nil", c[6] or "nil" })
    end)
  end

  it("the walk passes the held step and its waiting turn-in, naming them threat, and stops at the next open step", function()
    local steps = {
      { id = "g#1", guide = "g", elements = { el("complete", HELD) }, guards = {}, warnings = {} },
      { id = "g#2", guide = "g", elements = { el("turnin", HELD) }, guards = {}, warnings = {} },
      { id = "g#3", guide = "g", elements = { el("complete", SAFE) }, guards = {}, warnings = {} },
    }
    local st = stateWith({ [HELD] = true, [SAFE] = true }, {}, { [HELD] = 32 })
    local step, position, _, skipped = Port.Current(steps, ctx, st)
    expect({ step.id, position }).to_equal({ "g#3", 3 })
    expect(skipped).to_equal({ { position = 1, id = "g#1", why = "threat" }, { position = 2, id = "g#2", why = "threat" } })
    local unheld = stateWith({ [HELD] = true, [SAFE] = true }, {}, {})
    expect((Port.Current(steps, ctx, unheld)).id).to_equal("g#1")
  end)

  local function route(nextMap)
    return {
      { id = "g#1", guide = "g", point = { uiMapId = 1441, x = 0.46, y = 0.5 }, elements = { el("accept", HELD) }, guards = {}, warnings = {} },
      { id = "g#2", guide = "g", point = { uiMapId = nextMap, x = 0.5, y = 0.5 }, elements = { el("accept", SAFE) }, guards = {}, warnings = {} },
    }
  end
  local HOLDS = { [HELD] = 32 }

  it("the walk makes no trip for a held accept alone, and keeps it to come back to", function()
    local steps, st = route(1413), stateWith({}, {}, HOLDS)
    local step, position, _, skipped = Port.Current(steps, ctx, st)
    expect({ step.id, position }).to_equal({ "g#2", 2 })
    expect(skipped).to_equal({ { position = 1, id = "g#1", why = "threat" } })
    expect(Port.Passed(steps, 1, 2, ctx, st)).to_equal({ [HELD] = "held" })
    expect(Port.Passed(steps, 1, 2, ctx, stateWith({}, {}, {}))).to_equal({})
  end)

  it("the walk takes a held accept on the way when its next open step is in the same zone", function()
    local out = Port.Upcoming(route(1441), ctx, stateWith({}, {}, HOLDS), 2)
    expect({ out[1].step.id, out[2].step.id }).to_equal({ "g#1", "g#2" })
    expect(#Port.Upcoming(route(1441), ctx, stateWith({}, {}, HOLDS), 1)).to_equal(1)
  end)

  it("the walk leads to a step with an accept no threat holds, in any zone", function()
    local steps = route(1413)
    steps[1].elements[2] = el("accept", 1133)
    expect((Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).id).to_equal("g#1")
  end)

  it("the walk takes a held accept in the zone the player is in, not one in another", function()
    local function lead(map)
      local st = stateWith({}, {}, HOLDS)
      st.MapId = function() return map end
      return (Port.Current(route(1413), ctx, st)).id
    end
    expect({ lead(1441), lead(1456) }).to_equal({ "g#1", "g#2" })
  end)

  it("a grind step in the zone is no reason for the trip", function()
    local steps = route(1441)
    steps[2].elements = { { kind = "xp", level = 30 } }
    expect((Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).id).to_equal("g#2")
  end)

  it("a held accept before a grind step stays when the quest step after the grind is in its zone", function()
    local steps = route(1441)
    table.insert(steps, 2, { id = "g#x", guide = "g", point = { uiMapId = 1440, x = 0.5, y = 0.5 }, elements = { { kind = "xp", level = 30 } }, guards = {}, warnings = {} })
    expect((Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).id).to_equal("g#1")
    steps[2].elements[1].level = 32
    expect((Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).id).to_equal("g#x")
    steps[2].elements[1].level = 30
    steps[3].point.uiMapId = 1413
    expect((Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).id).to_equal("g#x")
  end)

  it("the mark waits at a step left for its zone until the walk is past the step shown after it", function()
    local steps = { { id = "g#1" }, { id = "g#2" }, { id = "g#3" }, { id = "g#4" } }
    local left = { { position = 1, id = "g#1", why = "threat" } }
    expect({ Port.MarkAt(steps, { id = "g#1" }, 2, left) }).to_equal({ 1, "g#2" })
    local waiting = { id = "g#1", shown = "g#2" }
    expect(Port.MarkAt(steps, waiting, 1, {})).to_be_nil()
    expect(Port.MarkAt(steps, waiting, 2, left)).to_be_nil()
    expect({ Port.MarkAt(steps, waiting, 3, left) }).to_equal({ 3 })
    expect({ Port.MarkAt(steps, waiting, 4, { left[1], { position = 3, id = "g#3", why = "far" } }) }).to_equal({ 3, "g#4" })
    local both = { left[1], { position = 2, id = "g#2", why = "threat" } }
    expect({ Port.MarkAt(steps, waiting, 3, both) }).to_equal({ 1, "g#3" })
    expect({ Port.MarkAt(steps, { id = "gone", shown = "g#2" }, 2, {}) }).to_equal({ 2 })
    expect({ Port.MarkAt(steps, nil, 2, { { position = 1, id = "g#1", why = "grey" } }) }).to_equal({ 2 })
  end)

  it("a guide with only held accepts left has no step", function()
    local steps = route(1413)
    steps[2] = nil
    expect(Port.Current(steps, ctx, stateWith({}, {}, HOLDS))).to_be_nil()
  end)
end)

describe("A guide step that only learns a flight path", function()
  local NEEDLES, FERALAS, BARRENS, BLUFF = 1441, 1444, 1413, 1456
  local function lead(playerMap, nextMap, hint, mark, guards, later)
    local steps = {
      { id = "g#1", guide = "g", point = { uiMapId = NEEDLES, x = 0.2, y = 0.3 }, elements = { el("turnin", HELD) }, guards = {}, warnings = {} },
      { id = "g#2", guide = "g", point = { uiMapId = FERALAS, x = 0.75, y = 0.44 }, elements = { { kind = "fp", location = "Mojache" } }, guards = {}, warnings = {} },
      { id = "g#3", guide = "g", point = { uiMapId = nextMap, x = 0.5, y = 0.5 }, elements = { el("accept", SAFE) }, guards = {}, warnings = {} },
    }
    local st = stateWith({}, {}, {})
    st.KnowsFlight = function() return false end
    if later then st.ZoneFrom = function() return st:Level() + later end end
    st.Done = function(_, q) return q == HELD end
    if hint then table.insert(steps, 2, { id = "g#h", guide = "g", point = { uiMapId = FERALAS, x = 0.7, y = 0.4 }, elements = { { kind = "note", noCount = true } }, guards = {}, warnings = {} }) end
    st.MapId = function() return playerMap end
    steps[1].guards = guards or {}
    local c = { mark = mark }
    for k, v in pairs(ctx) do c[k] = v end
    return (Port.Current(steps, c, st)).id
  end

  it("is left out when neither the player nor the next step is by it", function()
    expect(lead(BLUFF, NEEDLES)).to_equal("g#3")
  end)

  it("stays when the player is in its zone or the guide's zone before it", function()
    expect({ lead(FERALAS, BARRENS), lead(NEEDLES, BARRENS) }).to_equal({ "g#2", "g#2" })
  end)

  it("is left out when the route first goes to its zone more than three levels later", function()
    expect({ lead(NEEDLES, BARRENS, false, nil, nil, 13), lead(NEEDLES, BARRENS, false, nil, nil, 2), lead(FERALAS, BARRENS, false, nil, nil, 13) })
      .to_equal({ "g#3", "g#2", "g#2" })
  end)

  it("stays in the guide's zone before it when only a hint lies between", function()
    expect(lead(NEEDLES, BARRENS, true)).to_equal("g#2")
  end)

  it("stays from any zone once the route led there, until the path is learned", function()
    expect(lead(BLUFF, NEEDLES, false, { id = "g#1", led = "g#2" })).to_equal("g#2")
    expect(lead(BLUFF, NEEDLES, false, { id = "g#1", led = "g#1" })).to_equal("g#3")
  end)

  it("stays in the guide's zone before it when the step there is done and wanted its quest in the log", function()
    expect(lead(NEEDLES, BARRENS, false, nil, { { kind = "isOnQuest", questId = HELD } })).to_equal("g#2")
  end)

  it("stays when the next open step is in its zone, or the player's zone is unknown", function()
    expect({ lead(BLUFF, FERALAS), lead(nil, BARRENS) }).to_equal({ "g#2", "g#2" })
  end)
end)

describe("Port.Sample", function()
  it("spreads its picks over the whole list, and gives a short list as it is", function()
    local points = {}
    for i = 1, 100 do points[i] = i end
    expect(Port.Sample(points, 4)).to_equal({ 1, 26, 51, 76 })
    expect(#Port.Sample(points, 100)).to_equal(100)
    expect(Port.Sample(nil, 4)).to_equal({})
  end)
end)
