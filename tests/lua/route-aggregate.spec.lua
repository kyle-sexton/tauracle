-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: addon/Tauracle/Features/Survival/Holds.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: tests/fixtures/route/Route.lua
-- loads: tests/fixtures/route/Aggregate.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Sources/Aggregate/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Fill.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: tests/lua/support/RouteClient.lua
-- loads: tests/lua/support/RouteAggregate.lua

local ns = __addon_ns
local TestRouteAggregate = ns.TestRouteAggregate
local game, reset, act = TestRouteAggregate.game, TestRouteAggregate.reset, TestRouteAggregate.act
local withAggregate, routeState = TestRouteAggregate.withAggregate, TestRouteAggregate.routeState
local Route = ns.Facade.Route
local Port = ns.RoutePort
local AggregateRoute = ns.SourceAdapters.Aggregate.provides.RouteSource

describe("Aggregate adapter", function()
  it("probes the generated aggregate route for the player's faction", function()
    local ok, detail = ns.SourceAdapters.Aggregate.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("guides=2 steps=28 asOf=2026-11-19")
  end)

  it("gives the faction's steps band by band, each an aggregate step with its band's levels", function()
    local steps = AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1413 })
    expect(#steps).to_equal(28 + 59)
    expect({ steps[1].id, steps[1].guide, steps[1].variant, steps[1].first, steps[1].top }).to_equal({
      "10-17 The Barrens#1",
      "10-17 The Barrens",
      "aggregate",
      10,
      17,
    })
    expect(steps[26].guide).to_equal("18-21 Stonetalon Mountains")
    expect(steps[25].guide).to_equal("10-17 The Barrens")
    local alliance = AggregateRoute:StepsFor({ faction = "Alliance", uiMapId = 1439 })
    expect(#alliance).to_equal(3 + 8 + 59)
    expect(alliance[1].guide).to_equal("10-16 Darkshore")
  end)

  it("ends the walk in one grind step per level, after every guide, with no band", function()
    local steps = AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1413 })
    local first, last = steps[29], steps[#steps]
    expect({ first.id, first.guide, first.variant, first.top, first.text }).to_equal({
      "Grind#2",
      "Grind",
      "aggregate",
      nil,
      "Grind to level 2",
    })
    expect(first.elements).to_equal({ { kind = "xp", level = 2, text = "Grind to level 2" } })
    expect(last.id).to_equal("Grind#60")
  end)

  local function guide(name, from, uiMapId, to)
    return {
      name = name,
      from = from,
      to = to or from + 2,
      uiMapId = uiMapId,
      steps = { { elements = {}, guards = {}, warnings = {} } },
    }
  end

  local function guideOrder(steps, mark)
    local order = {}
    for _, step in ipairs(steps) do
      if step.guide ~= "Grind" and (mark == nil or step[mark]) then order[#order + 1] = step.guide end
    end
    return order
  end

  it(
    "puts the guides of bands the player has reached on his continent before those elsewhere, later bands after",
    function()
      local route = {
        factions = {
          Horde = {
            guide("28-29 Hillsbrad", 28, 1424),
            guide("30-32 Arathi", 30, 1417),
            guide("30-32 Barrens", 30, 1413),
            guide("33-34 Desolace", 33, 1443),
          },
        },
      }
      local steps = withAggregate(
        route,
        function() return AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1446, level = 30 }) end,
        { [1446] = 1414, [1424] = 1415, [1443] = 1414, [1417] = 1415 }
      )
      expect(guideOrder(steps)).to_equal({ "30-32 Barrens", "28-29 Hillsbrad", "30-32 Arathi", "33-34 Desolace" })
    end
  )

  it(
    "puts the guides of bands not reached on another continent after every band on the player's continent, marked away, and marks those on it near",
    function()
      local route = {
        factions = {
          Horde = {
            guide("30-32 Arathi", 30, 1417),
            guide("30-32 Barrens", 30, 1413),
            guide("33-34 Hillsbrad", 33, 1424),
            guide("35-37 Desolace", 35, 1443),
          },
        },
      }
      local steps = withAggregate(
        route,
        function() return AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1446, level = 30 }) end,
        { [1446] = 1414, [1424] = 1415, [1443] = 1414, [1417] = 1415 }
      )
      expect(guideOrder(steps)).to_equal({ "30-32 Barrens", "30-32 Arathi", "35-37 Desolace", "33-34 Hillsbrad" })
      expect(guideOrder(steps, "away")).to_equal({ "33-34 Hillsbrad" })
      expect(guideOrder(steps, "near")).to_equal({ "30-32 Barrens", "35-37 Desolace" })
    end
  )

  it(
    "marks only the player's own zone near where his continent is unknown (no map, or a map with no continent), so held work elsewhere never holds the walk back",
    function()
      local route = {
        factions = {
          Horde = {
            guide("30-32 Barrens", 30, 1413),
            guide("33-34 Riverglades", 33, 2548),
            guide("35-37 Desolace", 35, 1443),
          },
        },
      }
      local function marks(uiMapId)
        local near, away = 0, {}
        for _, step in ipairs(AggregateRoute:StepsFor({ faction = "Horde", uiMapId = uiMapId, level = 30 })) do
          if step.near then near = near + 1 end
          if step.away then away[#away + 1] = step.guide end
        end
        return near, away
      end
      withAggregate(route, function()
        local inRiverglades, awayThere = marks(2548)
        local nowhere, awayNowhere = marks(nil)
        local _, awayFromBarrens = marks(1413)
        expect({ inRiverglades, nowhere }).to_equal({ 1, 0 })
        expect(awayThere).to_equal({ "35-37 Desolace" })
        expect(awayNowhere).to_equal({ "33-34 Riverglades", "35-37 Desolace" })
        expect(awayFromBarrens).to_equal({ "33-34 Riverglades" })
      end, { [1443] = 1414 })
    end
  )

  it("puts the zone the player stands in first inside a band, then zones on the player's continent", function()
    local route = {
      factions = {
        Alliance = {
          guide("10-16 Westfall", 10, 1436, 16),
          guide("10-16 Loch Modan", 10, 1432, 16),
          guide("10-16 Darkshore", 10, 1439, 16),
          { name = "17-19 Ashenvale", from = 17, to = 19, uiMapId = 1440, steps = {} },
        },
      },
    }
    local function guidesFrom(uiMapId)
      return guideOrder(AggregateRoute:StepsFor({ faction = "Alliance", uiMapId = uiMapId }))
    end
    local fromDurotar, fromLoch = withAggregate(
      route,
      function() return guidesFrom(1411), guidesFrom(1432) end,
      { [1436] = 1415, [1432] = 1415, [1440] = 1414 }
    )
    expect(fromDurotar).to_equal({ "10-16 Darkshore", "10-16 Westfall", "10-16 Loch Modan" })
    expect(fromLoch).to_equal({ "10-16 Loch Modan", "10-16 Westfall", "10-16 Darkshore" })
  end)

  local function abilityWalk(level)
    local function at(id, ability)
      return { id = id, ability = ability, elements = { { kind = "accept", questId = id } }, guards = {}, warnings = {} }
    end
    local route = {
      factions = {
        Horde = {
          { name = "1-9 The Barrens", from = 1, to = 9, uiMapId = 1413, steps = { at(9), at(10, true) } },
          { name = "10-17 The Barrens", from = 10, to = 17, uiMapId = 1413, steps = { at(1), at(2) } },
          { name = "10-17 Durotar", from = 10, to = 17, uiMapId = 1411, steps = { at(3), at(4, true) } },
          { name = "10-17 Silverpine Forest", from = 10, to = 17, uiMapId = 1421, steps = { at(5, true), at(6) } },
          { name = "18-21 Ashenvale", from = 18, to = 21, uiMapId = 1440, steps = { at(8, true) } },
        },
      },
    }
    local steps = withAggregate(
      route,
      function() return AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1413, level = level }) end,
      { [1421] = 1415, [1440] = 1414 }
    )
    local order, tops = {}, {}
    for _, step in ipairs(steps) do
      if step.guide ~= "Grind" then
        order[#order + 1], tops[#tops + 1] = step.elements[1].questId, step.top
      end
    end
    return order, tops
  end

  it(
    "walks the ability steps of bands reached on the player's continent first, until 5 levels past their band, then the zone's outleveled guide",
    function()
      local order, tops = abilityWalk(12)
      expect(order).to_equal({ 10, 4, 9, 1, 2, 3, 5, 6, 8 })
      expect(tops).to_equal({ 14, 22, 9, 17, 17, 17, 17, 17, 21 })
    end
  )

  it(
    "keeps an ability step of the zone's outleveled guide with that guide once it is 5 levels past the band",
    function()
      local order, tops = abilityWalk(15)
      expect(order).to_equal({ 4, 9, 10, 1, 2, 3, 5, 6, 8 })
      expect(tops).to_equal({ 22, 9, 9, 17, 17, 17, 17, 17, 21 })
    end
  )

  it("leaves an outleveled ability step elsewhere in its guide with its band's top", function()
    local order, tops = abilityWalk(23)
    expect(order).to_equal({ 8, 9, 10, 1, 2, 3, 4, 5, 6 })
    expect(tops).to_equal({ 26, 9, 9, 17, 17, 17, 17, 17, 17 })
  end)

  it("walks no ability step first for a player above every band", function()
    local order, tops = abilityWalk(60)
    expect(order).to_equal({ 9, 10, 1, 2, 3, 4, 8, 5, 6 })
    expect(tops).to_equal({ 9, 9, 17, 17, 17, 17, 21, 17, 17 })
  end)

  local function chainRoute()
    local function at(id, chain)
      return {
        ability = chain ~= nil or nil,
        chain = chain,
        elements = { { kind = "accept", questId = id } },
        guards = {},
        warnings = {},
      }
    end
    return {
      factions = {
        Horde = {
          { name = "10-17 The Barrens", from = 10, to = 17, uiMapId = 1413, steps = { at(1), at(2) } },
          { name = "10-17 Silverpine Forest", from = 10, to = 17, uiMapId = 1421, steps = { at(5, { 5, 7 }), at(6) } },
          { name = "10-17 Durotar", from = 10, to = 17, uiMapId = 1411, steps = { at(3) } },
        },
      },
    }
  end

  local function chainSteps(route, level, state)
    local steps = withAggregate(
      route,
      function() return AggregateRoute:StepsFor({ faction = "Horde", uiMapId = 1413, level = level, state = state }) end,
      { [1421] = 1415 }
    )
    local order, top = {}, nil
    for _, step in ipairs(steps) do
      if step.guide ~= "Grind" then order[#order + 1] = step.elements[1].questId end
      if step.elements[1].questId == 5 then top = step.top end
    end
    return order, top
  end

  local function chainWalk(level, done, log) return chainSteps(chainRoute(), level, routeState(done, log, level)) end

  it(
    "walks an ability step on another continent before a nearer zone, its top 5 levels past its band, once an earlier quest of its chain is turned in and his own zone has no work",
    function()
      local order, top = chainWalk(12, { [7] = true, [1] = true, [2] = true })
      expect({ order[1], top }).to_equal({ 5, 22 })
      expect(chainWalk(12, { [7] = true })[1]).to_equal(1)
    end
  )

  it(
    "walks an ability step on another continent before a nearer zone while a quest of its chain is in the log",
    function() expect(chainWalk(12, { [1] = true, [2] = true }, { [7] = true })[1]).to_equal(5) end
  )

  it("keeps an ability step on another continent in its band while its chain is unbegun", function()
    local order, top = chainWalk(12)
    expect(order).to_equal({ 1, 2, 3, 5, 6 })
    expect(top).to_equal(17)
  end)

  it(
    "walks an ability step on another continent before a nearer zone, its chain unbegun, from its band's last level on, so a continent with work enough never outlevels it",
    function()
      local order, top = chainWalk(17, { [1] = true, [2] = true })
      expect({ order[1], top }).to_equal({ 5, 22 })
      expect((chainWalk(16))).to_equal({ 1, 2, 3, 5, 6 })
    end
  )

  it(
    "walks an unbegun ability step on another continent before a nearer zone when no other quest teaches its lesson, until 5 levels past its band",
    function()
      local route = chainRoute()
      route.factions.Horde[2].steps[1].sole = true
      local order, top = chainSteps(route, 12, routeState({ [1] = true, [2] = true }, nil, 12))
      expect({ order[1], top }).to_equal({ 5, 22 })
      route = chainRoute()
      route.factions.Horde[2].steps[1].sole = true
      order, top = chainSteps(route, 23, routeState(nil, nil, 23))
      expect(order).to_equal({ 1, 2, 3, 5, 6 })
      expect(top).to_equal(17)
    end
  )

  it(
    "keeps a begun chain's step on another continent in its band, with its band's top, once the player is 5 levels past it",
    function()
      local order, top = chainWalk(23, { [7] = true })
      expect(order).to_equal({ 1, 2, 3, 5, 6 })
      expect(top).to_equal(17)
    end
  )

  it("reads the game's quest log when the context carries no route state", function()
    reset(12)
    game.done = { [7] = true }
    local order = chainSteps(chainRoute(), 12, nil)
    reset()
    expect(order).to_equal({ 5, 1, 2, 3, 6 })
  end)

  it(
    "walks a chain step once its chain begins and the step it leads with closes, before the rest of that zone, on the same route data and level",
    function()
      local function after(begins)
        local route, done, log = chainRoute(), { [1] = true, [2] = true }, {}
        local more = route.factions.Horde[3].steps
        for q = 8, 10 do
          more[#more + 1] = { elements = { { kind = "accept", questId = q } }, guards = {}, warnings = {} }
        end
        local state = routeState(done, log, 12)
        local first = chainSteps(route, 12, state)[1]
        log[7] = begins
        local kept = chainSteps(route, 12, state)[1]
        done[3] = true
        return { first, kept, chainSteps(route, 12, state)[1] }
      end
      expect(after(true)).to_equal({ 3, 3, 5 })
      expect(after(nil)).to_equal({ 3, 3, 8 })
    end
  )

  it("fails the probe when the aggregate route did not load", function()
    local ok, detail = withAggregate(nil, ns.SourceAdapters.Aggregate.probe)
    expect(ok).to_equal(false)
    expect(string.find(detail, "node tools/route.mjs --aggregate", 1, true) ~= nil).to_equal(true)
  end)
end)

describe("Route source choice", function()
  it("serves a level only when one of its guides covers it, or when its guides carry no levels", function()
    local steps = { { first = 6, top = 11 }, { first = 14, top = 16 } }
    expect(Port.Serves(steps, 11)).to_equal(true)
    expect(Port.Serves(steps, 12)).to_equal(false)
    expect(Port.Serves(steps, 14)).to_equal(true)
    expect(Port.Serves({ {}, {} }, 40)).to_equal(true)
  end)

  it("ranks RestedXP before the aggregate when the plan names no order", function()
    reset(10)
    TauracleCharacter = { mode = "fast" }
    expect(ns.Plan:SourceOrder("RouteSource", "StepsFor")).to_equal({ "RestedXP", "Aggregate" })
    local answers = ns.Sources:Answers("RouteSource", "StepsFor", Route:Context())
    expect({ answers[1].provenance.sourceId, answers[2].provenance.sourceId }).to_equal({ "RestedXP", "Aggregate" })
    reset(9)
    expect(Route:Current().provenance.sourceId).to_equal("RestedXP")
  end)

  it("falls back to the aggregate past the end of the RestedXP chain", function()
    reset(13)
    local current = Route:Current()
    expect(current.provenance.sourceId).to_equal("Aggregate")
    expect(current.value.variant).to_equal("aggregate")
    expect(current.value.guide).to_equal("10-17 The Barrens")
  end)

  it("falls back for a character whose RestedXP chain stops early, and keeps its class quests", function()
    reset(11, "WARRIOR", "Orc")
    game.done = { [110] = true, [101] = true }
    local ids = {}
    local current = Route:Current()
    expect(current.provenance.sourceId).to_equal("Aggregate")
    for _ = 1, 3 do
      local step = Route:Current().value
      ids[#ids + 1] = step.elements[1].questId
      act(step)
    end
    expect(ids[1]).to_equal(105)
  end)

  it("falls back in safe mode too, where the survival chain ends sooner", function()
    reset(13)
    TauracleCharacter = { mode = "fast", safe = true }
    expect(Route:Current().provenance.sourceId).to_equal("Aggregate")
    TauracleCharacter = { mode = "fast" }
  end)

  it("never takes another race's or class's quest and is off in complete mode", function()
    reset(13, "WARRIOR", "Orc")
    for _ = 1, 30 do
      local current = Route:Current()
      if not current then break end
      act(current.value)
    end
    expect(game.accepted[107]).to_be_nil()
    expect(game.accepted[105]).to_equal(true)
    TauracleCharacter = { mode = "complete" }
    expect(Route:Current()).to_be_nil()
    TauracleCharacter = { mode = "fast" }
  end)
end)

describe("Aggregate replay", function()
  it("walks 20 aggregate steps with quest events and advances through each", function()
    reset(13, "WARRIOR", "Tauren")
    Route.lastId = nil
    local seen, last = {}, 0
    for _ = 1, 20 do
      local current = Route:Current()
      expect(current.value.variant).to_equal("aggregate")
      expect(seen[current.value.id]).to_be_nil()
      seen[current.value.id] = true
      local index = current.value.top * 1000 + current.position
      expect(index > last).to_equal(true)
      last = index
      act(current.value)
      ns.Events:Dispatch("QUEST_LOG_UPDATE")
    end
    expect(game.done[102]).to_equal(true)
  end)

  it("never skips ahead because a quest late in the zone is already done", function()
    reset(13)
    game.done = { [116] = true }
    expect(Route:Current().value.elements[1].questId).to_equal(110)
  end)

  it("holds a follow-up until its prerequisite is turned in, and drops a quest whose rival is done", function()
    reset(13)
    local steps = AggregateRoute:StepsFor({ faction = "Horde" })
    local ctx, follow, oasis = Route:Context()
    for _, step in ipairs(steps) do
      local e = step.elements[1]
      if e.kind == "accept" and e.questId == 102 then follow = step end
      if e.kind == "accept" and e.questId == 116 then oasis = step end
    end
    local state = {
      Done = function(_, q) return game.done[q] == true end,
      InLog = function() return false end,
      Level = function() return 13 end,
    }
    expect(Port.Applies(follow, ctx, state)).to_equal(false)
    game.done[101] = true
    expect(Port.Applies(follow, ctx, state)).to_equal(true)
    expect(Port.Applies(oasis, ctx, state)).to_equal(true)
    game.done[117] = true
    expect(Port.Applies(oasis, ctx, state)).to_equal(false)
  end)

  it("drops a quest whose rival is in the log, not only once the rival is turned in", function()
    local rival =
      { elements = { { kind = "accept", questId = 1521 } }, guards = { { kind = "noneTaken", questIds = { 1518 } } } }
    local log = {}
    local state = {
      Done = function() return false end,
      InLog = function(_, q) return log[q] == true end,
      Level = function() return 5 end,
    }
    expect(Port.Applies(rival, Route:Context(), state)).to_equal(true)
    log[1518] = true
    expect(Port.Applies(rival, Route:Context(), state)).to_equal(false)
  end)
end)

describe("Route preview", function()
  it("journals the next three steps for a level, keyed so the journal reader prints each", function()
    reset(1)
    local upcoming = Route:Preview(13)
    expect(#upcoming).to_equal(3)
    local entry = TauracleJournal.entries[#TauracleJournal.entries]
    expect(entry.kind).to_equal("route-preview")
    expect(entry.subject).to_equal("level:13")
    expect(entry.data).to_equal({
      level = 13,
      count = 3,
      source = "Aggregate",
      variant = "aggregate",
      s1 = "10-17 The Barrens#1",
      s2 = "10-17 The Barrens#2",
      s3 = upcoming[3].step.id,
    })
    expect(game.level).to_equal(1)
  end)

  it("journals no steps past the end of every route", function()
    local upcoming = Route:Preview(60)
    expect(#upcoming).to_equal(0)
    expect(TauracleJournal.entries[#TauracleJournal.entries].data).to_equal({
      level = 60,
      count = 0,
      source = "none",
      variant = "none",
    })
  end)
end)
