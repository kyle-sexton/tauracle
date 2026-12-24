-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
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
local game, continents, pays = TestRouteAggregate.game, TestRouteAggregate.continents, TestRouteAggregate.pays
local reset, routeState = TestRouteAggregate.reset, TestRouteAggregate.routeState
local api = ns.ClientApi
local Route = ns.Facade.Route
local AggregateRoute = ns.SourceAdapters.Aggregate.provides.RouteSource

describe("Aggregate adapter", function()
  local BARRENS, DUROTAR, ASHENVALE, DARKSHORE, SILVERPINE, STONETALON = 1413, 1411, 1440, 1439, 1421, 1442
  local ZONE_YARDS = 1000
  local ORIGIN = {
    [BARRENS] = { x = 0, instance = 1 },
    [DUROTAR] = { x = 1000, instance = 1 },
    [ASHENVALE] = { x = 3000, instance = 1 },
    [DARKSHORE] = { x = 9000, instance = 1 },
    [SILVERPINE] = { x = 0, instance = 0 },
  }
  local ROUND = { [BARRENS] = 1414, [DUROTAR] = 1414, [ASHENVALE] = 1414, [DARKSHORE] = 1414, [SILVERPINE] = 1415 }

  local function at(kind, q, uiMapId, x, more)
    local step = {
      elements = { { kind = kind, questId = q, objective = kind == "complete" and 1 or nil } },
      guards = {},
      warnings = {},
      point = { uiMapId = uiMapId, zx = x, zy = 0.5 },
    }
    for k, v in pairs(more or {}) do
      step[k] = v
    end
    return step
  end

  local function band(from, to, uiMapId, steps)
    return { name = from .. "-" .. to .. " " .. uiMapId, from = from, to = to, uiMapId = uiMapId, steps = steps }
  end

  local function planned(guides, player, body)
    local route, toWorld = ns.GeneratedAggregate, api.MapToWorld
    local known = {}
    for id, c in pairs(ROUND) do
      known[id], continents[id] = continents[id] or false, c
    end
    ns.GeneratedAggregate = { factions = { Horde = guides } }
    api.MapToWorld = function(uiMapId, x, y)
      local p = ORIGIN[uiMapId]
      if not p then return nil end
      return p.x + ZONE_YARDS * x, ZONE_YARDS * y, p.instance
    end
    player.log, player.done, player.gray, player.complete, player.held =
      player.log or {}, player.done or {}, player.gray or {}, player.complete or {}, player.held or {}
    local st = routeState(player.done, player.log)
    st.Level = function() return player.level end
    st.Complete = function(_, q) return player.complete[q] == true end
    st.Objective = st.Complete
    st.Held = function(_, q) return player.held[q] end
    st.GrayAt = function(_, q, level) return player.gray[q] ~= nil and level >= player.gray[q] end
    st.HoldLimit = function() return player.limit end
    local function steps()
      local ctx =
        { faction = "Horde", uiMapId = player.uiMapId, x = player.x or 0.5, y = 0.5, level = player.level, state = st }
      return AggregateRoute:StepsFor(ctx), ctx
    end
    local function open(n)
      local list, ctx = steps()
      local out = {}
      for _, s in ipairs(list) do
        local e = ns.RoutePort.Open(s, ctx, st, player.level)
        if e and #out < n then out[#out + 1] = e.kind .. " " .. (e.questId or e.level) end
      end
      return out
    end
    local ok, err = pcall(body, open, player, steps)
    for id, c in pairs(known) do
      continents[id] = c or nil
    end
    ns.GeneratedAggregate, api.MapToWorld = route, toWorld
    assert(ok, err)
  end

  it(
    "walks every open step of the player's zone first, nearest first, whatever band it is from, up to 3 levels ahead",
    function()
      planned(
        {
          band(28, 30, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }),
          band(30, 32, BARRENS, { at("accept", 2, BARRENS, 0.1), at("accept", 3, BARRENS, 0.6) }),
          band(33, 35, BARRENS, { at("accept", 4, BARRENS, 0.7) }),
          band(34, 35, BARRENS, { at("accept", 5, BARRENS, 0.5) }),
        },
        { level = 30, uiMapId = BARRENS, x = 0.5 },
        function(open) expect(open(4)).to_equal({ "accept 3", "accept 4", "accept 2", "accept 1" }) end
      )
    end
  )

  it(
    "goes next to the zone whose quests pay most over grinding for the time they take, the trip counted to 15 minutes, and stays to grind when none does",
    function()
      local silverpine = {}
      for q = 1, 6 do
        pays[q] = 5000
      end
      for q = 10, 14 do
        silverpine[#silverpine + 1] = at("accept", q, SILVERPINE, 0.5)
      end
      planned({
        band(
          30,
          32,
          DARKSHORE,
          { at("accept", 1, DARKSHORE, 0.5), at("accept", 2, DARKSHORE, 0.5), at("accept", 3, DARKSHORE, 0.5) }
        ),
        band(30, 32, ASHENVALE, { at("accept", 4, ASHENVALE, 0.5), at("accept", 5, ASHENVALE, 0.5) }),
        band(30, 32, SILVERPINE, silverpine),
        band(
          30,
          32,
          DUROTAR,
          { at("accept", 6, DUROTAR, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }) }
        ),
      }, { level = 30, uiMapId = BARRENS }, function(open, player)
        expect(open(1)).to_equal({ "accept 10" })
        for q = 10, 14 do
          player.done[q] = true
        end
        expect(open(1)).to_equal({ "accept 4" })
        player.done[4], player.done[5] = true, true
        expect(open(1)).to_equal({ "accept 1" })
        for q = 1, 3 do
          pays[q] = 900
        end
        player.level = 31
        player.done[1] = true
        expect(open(1)).to_equal({ "xp 32" })
      end)
      for q = 1, 6 do
        pays[q] = nil
      end
    end
  )

  it(
    "leaves an accept whose quest also needs a zone with no open step until after the grind steps, unless it is an ability quest's",
    function()
      local guides = function(ability)
        return {
          band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9, ability) }),
          band(30, 32, ASHENVALE, { at("turnin", 2, ASHENVALE, 0.5, ability), at("accept", 3, ASHENVALE, 0.5) }),
        }
      end
      planned(guides(), { level = 30, uiMapId = BARRENS }, function(open, player)
        expect(open(2)).to_equal({ "accept 1", "accept 2" })
        player.done[1], player.done[3] = true, true
        local last = open(40)
        expect({ last[1], last[#last] }).to_equal({ "xp 31", "accept 2" })
      end)
      planned(
        guides({ ability = true, chain = { 2 } }),
        { level = 30, uiMapId = BARRENS, done = { [3] = true } },
        function(open) expect(open(2)).to_equal({ "accept 2", "accept 1" }) end
      )
    end
  )

  it(
    "leaves an accept the threat check holds until after the grind steps, makes no trip for it nor for a quest that needs its zone, and still walks an ability quest's",
    function()
      local guides = function(ability)
        local ashenvale = { at("turnin", 2, ASHENVALE, 0.5) }
        for q = 10, 17 do
          ashenvale[#ashenvale + 1] = at("accept", q, ASHENVALE, 0.5, q == 17 and ability or nil)
        end
        return {
          band(30, 32, ASHENVALE, ashenvale),
          band(30, 32, DUROTAR, { at("accept", 1, DUROTAR, 0.5), at("accept", 2, DUROTAR, 0.1) }),
        }
      end
      local held = {}
      for q = 10, 17 do
        held[q] = 32
      end
      pays[1], pays[2] = 4000, 4000
      planned(guides(), { level = 30, uiMapId = BARRENS, held = held }, function(open)
        local list = open(40)
        expect({ list[1], list[2] }).to_equal({ "accept 1", "xp 31" })
        local last = {}
        for i = #list - 8, #list do
          last[#last + 1] = list[i]
        end
        table.sort(last)
        expect(last).to_equal({
          "accept 10",
          "accept 11",
          "accept 12",
          "accept 13",
          "accept 14",
          "accept 15",
          "accept 16",
          "accept 17",
          "accept 2",
        })
      end)
      planned(guides(), { level = 30, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 10" }) end)
      planned(
        guides({ ability = true, chain = { 17 } }),
        { level = 30, uiMapId = BARRENS, held = held },
        function(open) expect(open(1)).to_equal({ "accept 17" }) end
      )
      pays[1], pays[2] = nil, nil
    end
  )

  it(
    "walks the objective of a quest in the log at once, whether or not the zone it is handed in has an open step",
    function()
      planned(
        {
          band(30, 32, BARRENS, { at("complete", 1, BARRENS, 0.5) }),
          band(30, 32, ASHENVALE, { at("turnin", 1, ASHENVALE, 0.5) }),
        },
        { level = 30, uiMapId = BARRENS, log = { [1] = true } },
        function(open) expect(open(2)).to_equal({ "complete 1", "xp 31" }) end
      )
    end
  )

  it("crosses for no band of the next 3 levels, only for one he has reached", function()
    local guides = function(from)
      local silverpine = {}
      for q = 10, 14 do
        silverpine[#silverpine + 1] = at("accept", q, SILVERPINE, 0.5)
      end
      return { band(30, 32, DARKSHORE, { at("accept", 1, DARKSHORE, 0.5) }), band(from, 35, SILVERPINE, silverpine) }
    end
    planned(guides(31), { level = 30, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
    planned(guides(30), { level = 30, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 10" }) end)
  end)

  it(
    "takes his own zone before one with more open steps where the map gives no distance, but not before the step it leads with",
    function()
      planned({
        band(30, 32, ASHENVALE, { at("accept", 2, ASHENVALE, 0.5), at("accept", 3, ASHENVALE, 0.5) }),
        band(30, 32, STONETALON, { at("accept", 1, STONETALON, 0.5) }),
      }, { level = 30, uiMapId = STONETALON }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
      planned({
        band(
          30,
          32,
          BARRENS,
          { at("accept", 1, BARRENS, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }) }
        ),
        band(30, 32, ASHENVALE, { at("accept", 2, ASHENVALE, 0.5) }),
      }, { level = 30, uiMapId = DUROTAR }, function(open, player)
        expect(open(1)).to_equal({ "accept 2" })
        player.uiMapId, player.done[7] = BARRENS, true
        expect(open(1)).to_equal({ "accept 2" })
      end)
    end
  )

  it(
    "does the work of a quest in the log that turns gray within 3 levels first in his zone, then in another before any new quest",
    function()
      local guides = {
        band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("complete", 2, BARRENS, 0.9) }),
        band(24, 26, ASHENVALE, { at("complete", 3, ASHENVALE, 0.5) }),
        band(30, 32, DUROTAR, { at("accept", 4, DUROTAR, 0.5) }),
      }
      planned(
        guides,
        { level = 29, uiMapId = BARRENS, log = { [2] = true, [3] = true }, gray = { [2] = 33, [3] = 33 } },
        function(open) expect(open(2)).to_equal({ "accept 1", "complete 2" }) end
      )
      planned(
        guides,
        { level = 30, uiMapId = BARRENS, log = { [2] = true, [3] = true }, gray = { [2] = 33, [3] = 34 } },
        function(open) expect(open(2)).to_equal({ "complete 2", "accept 1" }) end
      )
      planned(
        guides,
        { level = 30, uiMapId = BARRENS, done = { [1] = true, [2] = true }, log = { [3] = true }, gray = { [3] = 33 } },
        function(open) expect(open(1)).to_equal({ "complete 3" }) end
      )
      planned(
        guides,
        { level = 30, uiMapId = BARRENS, done = { [1] = true, [2] = true }, log = { [3] = true }, gray = { [3] = 34 } },
        function(open)
          pays[3] = 100
          local first = open(1)
          pays[3] = nil
          expect(first).to_equal({ "accept 4" })
        end
      )
    end
  )

  it("takes a quest whose pay the data does not know where he stands", function()
    pays[1] = false
    planned(
      { band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5) }) },
      { level = 30, uiMapId = BARRENS },
      function(open)
        local first = open(1)
        pays[1] = nil
        expect(first).to_equal({ "accept 1" })
      end
    )
  end)

  it("goes to a mount quest before any other zone, whatever it pays, and not back for its unfinished work", function()
    local guides = {
      band(30, 32, DUROTAR, { at("accept", 1, DUROTAR, 0.5) }),
      band(
        30,
        32,
        SILVERPINE,
        { at("accept", 2, SILVERPINE, 0.5, { mount = true }), at("complete", 2, SILVERPINE, 0.5, { mount = true }) }
      ),
    }
    pays[2] = 0
    planned(guides, { level = 30, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 2" }) end)
    planned(
      guides,
      { level = 30, uiMapId = BARRENS, log = { [2] = true } },
      function(open) expect(open(1)).to_equal({ "accept 1" }) end
    )
    pays[2] = nil
  end)

  it(
    "leaves the zone he is in for an ability quest once its band is over or it is about to turn gray, not before",
    function()
      local guides = {
        band(10, 17, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5, { ability = true, sole = true }) }),
        band(10, 30, BARRENS, { at("accept", 2, BARRENS, 0.5) }),
      }
      planned(guides, { level = 16, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 2" }) end)
      planned(guides, { level = 17, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
      planned(
        guides,
        { level = 14, uiMapId = BARRENS, gray = { [1] = 17 } },
        function(open) expect(open(1)).to_equal({ "accept 1" }) end
      )
    end
  )

  it("stays to grind only where there is a camp, and plans again when the quest log changes", function()
    local logIds, saved = {}, api.QuestLogIds
    api.QuestLogIds = function() return logIds end
    pays[1] = 100
    planned({
      band(30, 32, DUROTAR, {
        at("accept", 1, DUROTAR, 0.5),
        at("accept", 2, DUROTAR, 0.2, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }),
      }),
    }, { level = 30, uiMapId = BARRENS }, function(open, player, steps)
      local _, ctx = steps()
      ctx.state.CampHere = function() return player.camp end
      player.camp, player.level = true, 31
      expect(open(1)).to_equal({ "xp 32" })
      player.done[7], logIds = true, { 9 }
      expect(open(1)).to_equal({ "accept 2" })
      player.done[2], player.level = true, 30
      expect(open(1)).to_equal({ "xp 31" })
      player.camp, player.level = false, 31
      expect(open(1)).to_equal({ "accept 1" })
    end)
    pays[1], api.QuestLogIds = nil, saved
  end)

  it(
    "goes to a zone with three quests or more, follow-ups counted, instead of a grind of more than 40 kills",
    function()
      local chain = { at("accept", 1, DUROTAR, 0.5) }
      for q = 2, 3 do
        chain[q] = at("accept", q, DUROTAR, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 1 } } } })
      end
      local function first(steps, into)
        for q = 1, 3 do
          pays[q] = 100
        end
        local out
        planned({ band(30, 32, DUROTAR, steps) }, { level = 30, uiMapId = BARRENS }, function(open, player, run)
          local st = select(2, run()).state
          st.CampHere, st.Xp = function() return true end, function() return into, 55100 end
          player.level = 31
          out = open(1)[1]
        end)
        for q = 1, 3 do
          pays[q] = nil
        end
        return out
      end
      expect({ first(chain, 0), first(chain, 54000), first({ chain[1] }, 0) }).to_equal({ "accept 1", "xp 32", "xp 32" })
    end
  )

  local function farZone(uiMapId, count, player, body)
    local list = {}
    for q = 1, count do
      list[q], pays[q] = at("accept", q, uiMapId, 0.4 + q / 10), 100
    end
    pays[9] = 100
    local ok, err = pcall(
      planned,
      { band(33, 36, uiMapId, list), band(30, 32, ASHENVALE, { at("accept", 9, ASHENVALE, 0.5) }) },
      player,
      function(open, p, run)
        local st = select(2, run()).state
        st.CampHere, st.CampNear = function() return p.camp ~= false end, function() return true end
        st.Xp = function() return p.into or 0, 55100 end
        p.level = 31
        body(open, p, run)
      end
    )
    pays[9] = nil
    for q = 1, count do
      pays[q] = nil
    end
    assert(ok, err)
  end

  it("keeps on to a zone on the other continent through zones on the way and as the grind gets short", function()
    farZone(SILVERPINE, 3, { uiMapId = BARRENS }, function(open, p)
      local out = { open(1)[1] }
      p.uiMapId = ASHENVALE
      out[2] = open(1)[1]
      p.into, p.uiMapId = 54000, STONETALON
      out[3] = open(1)[1]
      expect(table.concat(out, ",")).to_equal("accept 1,accept 1,accept 1")
    end)
  end)

  it(
    "grinds out a level that is 40 kills or fewer away rather than cross the sea, camp on the map or near it",
    function()
      for _, camp in ipairs({ true, false }) do
        farZone(
          SILVERPINE,
          2,
          { uiMapId = BARRENS, into = 54000, camp = camp, done = { [9] = true } },
          function(open) expect(tostring(camp) .. open(1)[1]).to_equal(tostring(camp) .. "xp 32") end
        )
      end
    end
  )

  it("drops a lead it chose while another source led", function()
    planned({
      band(28, 32, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }),
      band(28, 32, BARRENS, { at("accept", 2, BARRENS, 0.5) }),
    }, { level = 30, uiMapId = ASHENVALE }, function(_, player, steps)
      local ctx = select(2, steps())
      local function lead(uiMapId, led)
        ctx.uiMapId, ctx.led = uiMapId, led
        return ns.RoutePort.Current(AggregateRoute:StepsFor(ctx), ctx, ctx.state).elements[1].questId
      end
      expect({ lead(ASHENVALE, "RestedXP"), lead(BARRENS, "RestedXP"), lead(ASHENVALE, "Aggregate") }).to_equal({
        1,
        2,
        2,
      })
    end)
  end)

  it("goes on to the stop saved before a reload", function()
    planned({
      band(28, 32, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }),
      band(28, 32, BARRENS, { at("accept", 2, BARRENS, 0.5) }),
    }, { level = 30, uiMapId = ASHENVALE }, function(_, player, steps)
      local ctx = select(2, steps())
      local function lead(uiMapId, saved)
        ctx.uiMapId, ctx.led, ctx.lead = uiMapId, "none", saved
        ns.GeneratedAggregate = { factions = ns.GeneratedAggregate.factions }
        return ns.RoutePort.Current(AggregateRoute:StepsFor(ctx), ctx, ctx.state)
      end
      local first = ns.RoutePort.LeadKey(lead(ASHENVALE))
      expect({
        lead(BARRENS).elements[1].questId,
        lead(BARRENS, first).elements[1].questId,
        lead(BARRENS, "gone").elements[1].questId,
      }).to_equal({ 2, 1, 2 })
    end)
  end)

  it(
    "keeps the stop saved before a login while the quest log is unread, and goes on to it once the log arrives",
    function()
      reset(10)
      local after, ids, timers = api.After, api.QuestLogIds, {}
      local saved = "10-17 The Barrens#5|complete|107"
      ns.Plan:Character().route = { lead = saved }
      api.After = function(_, fn) timers[#timers + 1] = fn end
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      local ok, out = pcall(function()
        local unread = Route:Current().value.id
        local kept = ns.Plan:Character().route.lead
        game.log[107] = true
        api.QuestLogIds = function() return { 107 } end
        return { unread, kept, Route:Current().value.id }
      end)
      api.After, api.QuestLogIds = after, ids
      for _, fn in ipairs(timers) do
        fn()
      end
      ns.Plan:Character().route = nil
      reset()
      assert(ok, out)
      expect(out).to_equal({ "10-17 The Barrens#1", saved, "10-17 The Barrens#5" })
    end
  )

  it(
    "takes no quest that pays nothing, nor one that needs another zone and pays less than its trip or turns gray before he is back",
    function()
      local guides = {
        band(30, 32, BARRENS, {
          at("accept", 1, BARRENS, 0.5),
          at("accept", 2, BARRENS, 0.6),
          at("accept", 3, BARRENS, 0.7),
          at("accept", 5, BARRENS, 0.8),
        }),
        band(
          30,
          32,
          SILVERPINE,
          { at("turnin", 2, SILVERPINE, 0.5), at("turnin", 3, SILVERPINE, 0.5), at("accept", 4, SILVERPINE, 0.5) }
        ),
      }
      pays[2], pays[5] = 500, 0
      planned(guides, { level = 30, uiMapId = BARRENS, gray = { [3] = 33 } }, function(open)
        local list = open(3)
        pays[2], pays[5] = nil, nil
        expect(list).to_equal({ "accept 1", "accept 4", "xp 31" })
      end)
    end
  )

  it(
    "keeps its order, and the step it leads with, until that step closes: a step that comes nearer on the way is not taken in between",
    function()
      planned({
        band(
          30,
          32,
          BARRENS,
          { at("accept", 1, BARRENS, 0.2), at("accept", 2, BARRENS, 0.6), at("accept", 3, BARRENS, 0.9) }
        ),
      }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(open, player, steps)
        expect(open(3)).to_equal({ "accept 2", "accept 3", "accept 1" })
        local before = steps()
        player.x = 0.2
        expect(steps() == before).to_equal(true)
        player.level = 31
        expect(open(3)).to_equal({ "accept 2", "accept 3", "accept 1" })
        player.done[2] = true
        expect(open(2)).to_equal({ "accept 1", "accept 3" })
      end)
    end
  )

  it(
    "keeps the step he crossed for in the lead once he lands, though its quest also needs a zone with no open step there",
    function()
      local function guides(from, ahead)
        return {
          band(from, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5) }),
          band(40, 42, DUROTAR, { at("turnin", 1, DUROTAR, 0.5) }),
          band(51, 51, DUROTAR, ahead and { at("accept", 2, DUROTAR, 0.5) } or {}),
        }
      end
      planned(guides(50), { level = 48, uiMapId = BARRENS }, function(open, player)
        expect(open(1)).to_equal({ "accept 1" })
        player.uiMapId = SILVERPINE
        expect(open(1)).to_equal({ "accept 1" })
      end)
      planned(guides(48, true), { level = 48, uiMapId = BARRENS }, function(open, player)
        open(1)
        player.done[2] = true
        local lead = open(1)
        player.uiMapId = SILVERPINE
        expect(open(1)).to_equal(lead)
      end)
    end
  )

  it("crosses for no accept the threat check holds, the way he would not walk to one on his own continent", function()
    planned(
      { band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5), at("accept", 3, SILVERPINE, 0.5) }) },
      { level = 48, uiMapId = BARRENS, held = { [1] = 52 } },
      function(open) expect(open(2)).to_equal({ "accept 3", "xp 49" }) end
    )
    planned(
      { band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5) }) },
      { level = 48, uiMapId = BARRENS, held = { [1] = 52 } },
      function(open) expect(open(1)).to_equal({ "xp 49" }) end
    )
  end)

  it("plans again at each level, the step it leads with kept", function()
    planned({
      band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9) }),
      band(34, 35, BARRENS, { at("accept", 3, BARRENS, 0.6) }),
    }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(open, player)
      expect(open(2)).to_equal({ "accept 1", "accept 2" })
      player.level = 31
      expect(open(3)).to_equal({ "accept 1", "accept 3", "accept 2" })
    end)
  end)

  it(
    "keeps its order while the client gives no map (a loading screen, a dungeon, a boat), until he levels or the step it leads with closes",
    function()
      planned({
        band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.9), at("accept", 2, BARRENS, 0.5) }),
      }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(_, player, steps)
        local before = steps()
        player.uiMapId = nil
        expect(steps() == before).to_equal(true)
        player.uiMapId = BARRENS
        expect(steps() == before).to_equal(true)
        player.uiMapId, player.level = nil, 31
        expect(steps() == before).to_equal(false)
        player.uiMapId, player.level = BARRENS, 30
        before = steps()
        player.uiMapId, player.done[2] = nil, true
        expect(steps() == before).to_equal(false)
      end)
    end
  )

  it("plans again when the threat hold is turned off or on, or what it holds for changes", function()
    planned({
      band(
        30,
        32,
        BARRENS,
        { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.6), at("accept", 3, BARRENS, 0.7) }
      ),
    }, { level = 30, uiMapId = BARRENS, x = 0.5, held = { [2] = 32 }, limit = 3 }, function(open, player)
      expect(open(2)).to_equal({ "accept 1", "accept 3" })
      player.held, player.limit = {}, nil
      expect(open(3)).to_equal({ "accept 1", "accept 2", "accept 3" })
      player.held, player.limit = { [2] = 32 }, 3
      expect(open(2)).to_equal({ "accept 1", "accept 3" })
    end)
    local st = Route:Context().state
    local on = st:HoldLimit()
    ns.Settings:Set("threatHold", false)
    local off = st:HoldLimit()
    ns.Settings:Set("threatHold", true)
    expect({ type(on), type(off), st:HoldLimit() == on }).to_equal({ "number", "nil", true })
  end)

  it(
    "takes a guide's training step and profession step as known once a higher rank is in the spellbook, never from a lower one",
    function()
      local saved = { api.KnownSpell, api.SpellName, api.SpellSubtext, api.BookSpells }
      local book = { [3274] = { "First Aid", "Journeyman" }, [3029] = { "Claw", "Rank 2" } }
      local all = {
        [3273] = { "First Aid", "Apprentice" },
        [7924] = { "First Aid", "Expert" },
        [1082] = { "Claw", "Rank 1" },
        [5201] = { "Claw", "Rank 3" },
      }
      local function row(id) return book[id] or all[id] or {} end
      api.KnownSpell = function(id) return book[id] ~= nil end
      api.SpellName = function(id) return row(id)[1] end
      api.SpellSubtext = function(id) return row(id)[2] end
      api.BookSpells = function()
        local out = {}
        for id, s in pairs(book) do
          out[#out + 1] = { id = id, name = s[1] }
        end
        return out
      end
      local st, got = Route:Context().state, {}
      for i, id in ipairs({ 3273, 3274, 7924, 1082, 3029, 5201 }) do
        got[i] = st:KnowsSpell(id)
      end
      api.KnownSpell, api.SpellName, api.SpellSubtext, api.BookSpells = saved[1], saved[2], saved[3], saved[4]
      expect(got).to_equal({ true, true, false, true, true, false })
    end
  )

  local function checking(st, player)
    player.known = {}
    st.HoldKnown = function(_, q) return player.known == nil or player.known[q] == true end
    st.CheckHolds = function() return player.known == nil end
  end

  it("keeps the step he is crossing for up while the threat checks of a new level run, never the grind", function()
    planned(
      { band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5) }) },
      { level = 48, uiMapId = BARRENS },
      function(open, player, steps)
        expect(open(1)).to_equal({ "accept 1" })
        local _, ctx = steps()
        checking(ctx.state, player)
        player.level = 49
        expect(open(1)).to_equal({ "accept 1" })
        player.known = nil
        expect(open(1)).to_equal({ "accept 1" })
      end
    )
  end)

  it(
    "keeps the step he leads with up while its own check runs, and shows none, not the grind, once that step closed",
    function()
      planned(
        { band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9) }) },
        { level = 30, uiMapId = BARRENS, x = 0.5 },
        function(open, player, steps)
          expect(open(1)).to_equal({ "accept 1" })
          local _, ctx = steps()
          checking(ctx.state, player)
          player.level = 31
          expect(open(1)).to_equal({ "accept 1" })
          player.done[1] = true
          expect(steps()).to_equal(nil)
          player.known = { [2] = true }
          expect(open(1)).to_equal({ "accept 2" })
          player.known = nil
          expect(open(1)).to_equal({ "accept 2" })
        end
      )
    end
  )

  it("leaves the live route, its order and its steps' levels, as they were when another level is previewed", function()
    planned({
      band(
        30,
        32,
        BARRENS,
        { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9, { ability = true, chain = { 2 } }) }
      ),
      band(45, 47, SILVERPINE, { at("accept", 3, SILVERPINE, 0.5) }),
    }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(_, _, steps)
      local function marks(list)
        local out = {}
        for i, s in ipairs(list) do
          out[i] = table.concat({ s.id, tostring(s.top), tostring(s.away), tostring(s.near) }, " ")
        end
        return out
      end
      local before = steps()
      local was = marks(before)
      Route:Preview(45)
      expect(steps() == before).to_equal(true)
      expect(marks(steps())).to_equal(was)
    end)
  end)
end)
