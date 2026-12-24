-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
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
local game, player, reset = TestRouteAggregate.game, TestRouteAggregate.player, TestRouteAggregate.reset
local api = ns.ClientApi
local Route = ns.Facade.Route
local Port = ns.RoutePort
local AggregateRoute = ns.SourceAdapters.Aggregate.provides.RouteSource
local registry = ns.Sources

describe("Aggregate walk rules", function()
  local function step(kind, questId, top, guards)
    return {
      id = kind .. questId,
      variant = "aggregate",
      top = top,
      elements = { { kind = kind, questId = questId } },
      guards = guards or {},
      warnings = {},
    }
  end
  local function walkState(level, s)
    return {
      Done = function(_, q) return s.done[q] == true end,
      InLog = function(_, q) return s.log[q] == true end,
      Complete = function(_, q) return s.complete[q] == true end,
      Objective = function() return false end,
      Objectives = function() return 1 end,
      Level = function() return level end,
      Standing = s.standing,
    }
  end
  local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 35 }

  it("keeps the objective and turn-in of a quest in the log after the player outlevels its band", function()
    local steps = { step("complete", 2, 34), step("turnin", 2, 34) }
    local s = { done = {}, log = { [2] = true }, complete = {} }
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("complete2")
    s.complete[2] = true
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("turnin2")
    s.log[2], s.done[2] = nil, true
    expect(Port.Current(steps, ctx, walkState(35, s))).to_be_nil()
  end)

  it("keeps a quest he has not taken open past its band", function()
    local s = { done = {}, log = {}, complete = {} }
    expect(Port.Current({ step("accept", 1, 34) }, ctx, walkState(35, s)).id).to_equal("accept1")
  end)

  it("passes a turn-in whose quest is not finished, so work elsewhere comes first", function()
    local steps = { step("turnin", 3, 40), step("accept", 4, 40) }
    local s = { done = {}, log = { [3] = true }, complete = {} }
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept4")
  end)

  it("holds an accept that needs a reputation until the player has the standing", function()
    local friendly = { kind = "minreputation", factionId = 93, standing = 5 }
    local steps = { step("accept", 5, 40, { friendly }), step("accept", 6, 40) }
    local standing
    local s = { done = {}, log = {}, complete = {}, standing = function() return standing end }
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept6")
    standing = 4
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept6")
    standing = 5
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept5")
    local below = { elements = {}, guards = { { kind = "belowreputation", factionId = 93, standing = 5 } } }
    expect(Port.Applies(below, ctx, walkState(35, s))).to_equal(false)
    standing = 4
    expect(Port.Applies(below, ctx, walkState(35, s))).to_equal(true)
    expect(
      Port.Applies(step("accept", 5, 40, { friendly }), ctx, walkState(35, { done = {}, log = {}, complete = {} }))
    ).to_equal(true)
  end)

  it("drops an accept once each lesson its chain leads to has been taught by one quest or another", function()
    local steps =
      { step("accept", 5, 40, { { kind = "lesson", taught = { { 5, 20 }, { 5, 21 } } } }), step("accept", 6, 40) }
    local s = { done = {}, log = { [20] = true }, complete = {} }
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept5")
    s.done[20] = true
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept5")
    s.done[21] = true
    expect(Port.Current(steps, ctx, walkState(35, s)).id).to_equal("accept6")
  end)

  local function crossingWalk(quests, s, tweak)
    local here = step("complete", 9, 40)
    here.near = true
    local steps = {
      here,
      {
        id = "Grind#36",
        variant = "aggregate",
        elements = { { kind = "xp", level = 36 } },
        guards = {},
        warnings = {},
      },
    }
    for i = 1, quests do
      local q = 30 + i
      for _, kind in ipairs({ "accept", "turnin" }) do
        local far = step(kind, q, 40)
        far.away = true
        table.insert(steps, #steps, far)
      end
    end
    if tweak then tweak(steps) end
    s.log[9] = true
    local st = walkState(35, s)
    st.Held = function(_, q)
      if q == 9 then return s.heldHere end
      return s.held and s.held[q]
    end
    st.Gray = s.gray
    return Port.Current(steps, ctx, st).id
  end

  it("runs ahead to another continent while nothing on his own waits on the threat check", function()
    expect(crossingWalk(1, { done = {}, log = {}, complete = {} })).to_equal("complete9")
    expect(crossingWalk(1, { done = { [9] = true }, log = {}, complete = {} })).to_equal("accept31")
  end)

  it(
    "leaves work the threat check holds on his continent only for enough quests to hand in there, else grinds where he is",
    function()
      expect(crossingWalk(Port.AWAY_QUESTS - 1, { done = {}, log = {}, complete = {}, heldHere = 37 })).to_equal(
        "Grind#36"
      )
      expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = {}, complete = {}, heldHere = 37 })).to_equal("accept31")
    end
  )

  it("counts a quest in the log toward the crossing, and no quest whose objectives the threat check holds", function()
    expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = { [31] = true }, complete = {}, heldHere = 37 })).to_equal(
      "accept32"
    )
    local held = { [31] = 37 }
    expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = {}, complete = {}, heldHere = 37, held = held })).to_equal(
      "Grind#36"
    )
    expect(crossingWalk(Port.AWAY_QUESTS + 1, { done = {}, log = {}, complete = {}, heldHere = 37, held = held })).to_equal(
      "accept31"
    )
  end)

  it(
    "weighs only held work on his own continent: a quest held over there keeps no one home",
    function()
      expect(
        crossingWalk(
          2,
          { done = { [9] = true }, log = { [31] = true }, complete = {}, heldHere = nil, held = { [31] = 37 } }
        )
      ).to_equal("accept32")
    end
  )

  it("counts only turn-ins the walk can hand in there: not a filtered, uncounted or gray one", function()
    local held = { done = {}, log = {}, complete = {}, heldHere = 37 }
    local function with(change)
      return function(steps)
        for _, s in ipairs(steps) do
          local e = s.elements[1]
          if e.kind == "turnin" and e.questId == 31 then return change(e) end
        end
        error("no turn-in of quest 31")
      end
    end
    expect(crossingWalk(Port.AWAY_QUESTS, held)).to_equal("accept31")
    expect(crossingWalk(Port.AWAY_QUESTS, held, with(function(e) e.noCount = true end))).to_equal("Grind#36")
    expect(crossingWalk(Port.AWAY_QUESTS, held, with(function(e) e.filter = "Warrior" end))).to_equal("Grind#36")
    local gray =
      { done = {}, log = { [31] = true }, complete = {}, heldHere = 37, gray = function(_, q) return q == 31 end }
    expect(crossingWalk(Port.AWAY_QUESTS, gray)).to_equal("Grind#36")
    gray.complete[31] = true
    expect(crossingWalk(Port.AWAY_QUESTS, gray)).to_equal("turnin31")
  end)

  it("decides the crossing once per route refresh, for the same steps, state and level", function()
    local steps = {
      {
        id = "here",
        near = true,
        variant = "aggregate",
        top = 40,
        elements = { { kind = "complete", questId = 9 } },
        guards = {},
        warnings = {},
      },
      {
        id = "away",
        away = true,
        variant = "aggregate",
        top = 40,
        elements = { { kind = "accept", questId = 31 } },
        guards = {},
        warnings = {},
      },
      {
        id = "Grind#36",
        variant = "aggregate",
        elements = { { kind = "xp", level = 36 } },
        guards = {},
        warnings = {},
      },
    }
    local s = { done = {}, log = { [9] = true }, complete = {} }
    local st = walkState(35, s)
    local held = 37
    st.Held = function(_, q) return q == 9 and held or nil end
    local saved = Port.refresh
    Port.refresh = 1
    expect(Port.Current(steps, ctx, st).id).to_equal("Grind#36")
    held = nil
    s.done[9] = true
    expect(Port.Current(steps, ctx, st).id).to_equal("Grind#36")
    Port.refresh = 2
    expect(Port.Current(steps, ctx, st).id).to_equal("away")
    Port.refresh = nil
    held, s.done[9] = 37, nil
    expect(Port.Current(steps, ctx, st).id).to_equal("Grind#36")
    Port.refresh = saved
  end)

  it("shows a grind step to the next level once every guide step is done", function()
    reset(19)
    for q = 100, 120 do
      game.done[q] = true
    end
    local current = Route:Current()
    expect(current.provenance.sourceId).to_equal("Aggregate")
    expect(current.value.id).to_equal("Grind#20")
    expect(Route:View(current.value).text).to_equal("1000 xp to go - Grind to level 20")
  end)
end)

local function stepFor(kind, questId)
  for _, step in ipairs(AggregateRoute:StepsFor({ faction = "Horde" })) do
    if step.elements[1].kind == kind and step.elements[1].questId == questId then return step end
  end
end

describe("Aggregate warnings", function()
  local HOSTILE = { Horde = "hostile", Alliance = "hostile" }
  local STANDING = {
    { id = 900, name = "Kolkar Bloodcharger", level = 15, rank = "elite" },
    { id = 901, name = "Razormane Mystic", level = 16, rank = "normal" },
    { id = 902, name = "Old Windwalker", level = 60, rank = "rareelite" },
    { id = 903, name = "Hogger", level = 13, rank = "elite" },
  }
  local function stand(...)
    local spawns = { ... }
    ns.ThreatHolds:Forget()
    ns.Mobs = {
      Mob = function(_, id)
        for _, m in ipairs(STANDING) do
          if m.id == id then
            return { id = id, name = m.name, minLevel = m.level, maxLevel = m.level, rank = m.rank, react = HOSTILE }
          end
        end
      end,
      Near = function(_, uiMapId, x, y, dx, dy)
        local out = {}
        for _, s in ipairs(spawns) do
          if s.uiMapId == uiMapId and math.abs(s.x - x) <= dx and math.abs(s.y - y) <= dy then out[#out + 1] = s end
        end
        return out
      end,
      Spawns = function(_, id)
        local out = {}
        for _, s in ipairs(spawns) do
          if s.npcId == id then out[#out + 1] = s end
        end
        return out
      end,
    }
  end
  local function at(step, npcId, yards)
    local p = Route:Point(step)
    return { npcId = npcId, uiMapId = p.uiMapId, x = p.x + yards / api.MapSize(p.uiMapId), y = p.y }
  end
  local function careful(step) return Route:View(step).careful end

  it("names the mob at the step only while its pull is more than the player takes alone at his level", function()
    local step = stepFor("complete", 101)
    stand(at(step, 900, 10))
    reset(13)
    expect(careful(step)).to_equal({ "Kolkar Bloodcharger (level 15 elite) nearby" })
    reset(17)
    expect(careful(step)).to_be_nil()
    reset(16)
    expect(careful(step)).to_equal({ "Kolkar Bloodcharger (level 15 elite) nearby" })
    player.knows = 5487
    expect(careful(step)).to_be_nil()
  end)

  it("names it once when the step's own warning already does", function()
    local step = stepFor("complete", 101)
    local said = "Kolkar Bloodcharger (elite) is level 15 (+2): start it at full health."
    local guarded = setmetatable({ warnings = { said } }, { __index = step })
    stand(at(step, 900, 10))
    reset(13)
    expect(careful(guarded)).to_equal({ said })
  end)

  it("names the first mob too strong for him along the walk to a flight path he does not know", function()
    local step = {
      id = "x#1",
      variant = "standard",
      elements = { { kind = "fp", location = "Mojache", text = "Get the Camp Mojache flight path" } },
      guards = {},
      warnings = {},
      point = { uiMapId = 1413, zx = 0.5, zy = 0.2, space = "map" },
      points = { { uiMapId = 1413, zx = 0.5, zy = 0.5, space = "map" } },
    }
    local between = { npcId = 900, uiMapId = 1413, x = 0.5, y = 0.35 }
    local flights, known = ns.Flights, false
    ns.Flights = { Knows = function() return known end }
    reset(13)
    stand(between)
    expect(careful(step)).to_equal({ "Kolkar Bloodcharger (level 15 elite) on the way" })
    known = true
    expect(careful(step)).to_be_nil()
    known = false
    expect(careful(setmetatable({ elements = { { kind = "note", text = "Run south" } } }, { __index = step }))).to_be_nil()
    reset(17)
    expect(careful(step)).to_be_nil()
    ns.Flights = flights
  end)

  it("names a normal mob by its pull, not by its level alone", function()
    local step = stepFor("complete", 101)
    reset(13)
    stand(at(step, 901, 10))
    expect(careful(step)).to_be_nil()
    stand(at(step, 901, 10), at(step, 901, 12), at(step, 901, 14))
    expect(careful(step)).to_equal({ "Razormane Mystic (level 16) and 2 more nearby" })
  end)

  it("says nothing of a mob out of reach, nor of one roaming creature the data lists at several points", function()
    local step = stepFor("complete", 101)
    reset(13)
    stand(at(step, 900, 60))
    expect(careful(step)).to_be_nil()
    stand(at(step, 902, 5), at(step, 902, 500))
    expect(careful(step)).to_be_nil()
    stand(at(step, 902, 5))
    expect(careful(step)).to_equal({ "Old Windwalker (level 60 rare elite) nearby" })
  end)

  local function huntStep(step, q)
    return setmetatable({ elements = { { kind = "complete", questId = q, objective = 1 } } }, { __index = step })
  end

  local function withObjectives(byQuest, body)
    local sources = ns.Sources
    ns.Sources = {
      Ask = function(_, port, query, q)
        return port == "QuestSource" and query == "Quest" and byQuest[q] and { value = { objectives = { byQuest[q] } } }
          or nil
      end,
    }
    local ok, err = pcall(body)
    ns.Sources = sources
    if not ok then error(err, 0) end
  end

  it("names the one creature the step sends the player to kill, listed at a spawn out of reach on its walk", function()
    local HOGGER = { kind = "creature", name = "Hogger", npcs = { 903 }, required = 1 }
    local CASES = {
      { HOGGER, { "Hogger (level 13 elite) nearby" } },
      { { kind = "creature", name = "Hogger", npcs = { 903 }, required = 8 }, "nothing" },
      { { kind = "item", npcs = { 903, 901 }, required = 1 }, "nothing" },
      { { kind = "object", npcs = { 903 }, required = 1 }, "nothing" },
      { HOGGER, "nothing", done = true },
    }
    local step, objectives = stepFor("complete", 101), {}
    for i, c in ipairs(CASES) do
      objectives[9000 + i] = c[1]
    end
    local got, expected = {}, {}
    withObjectives(objectives, function()
      for i, c in ipairs(CASES) do
        reset(13)
        game.log[9000 + i], game.objectives[(9000 + i) .. ":1"] = true, c.done
        stand(at(step, 903, 160))
        got[i], expected[i] = careful(huntStep(step, 9000 + i)) or "nothing", c[2]
      end
    end)
    expect(got).to_equal(expected)
  end)

  it("judges two steps at one point each by the creature it sends the player to kill", function()
    local step = stepFor("complete", 101)
    local hunt = huntStep(step, 9000)
    withObjectives({ [9000] = { kind = "creature", npcs = { 903 }, required = 1 } }, function()
      reset(13)
      game.log[9000] = true
      stand(at(step, 903, 160))
      local got = { careful(step) or "nothing", careful(hunt) or "nothing", careful(step) or "nothing" }
      expect(got).to_equal({ "nothing", { "Hogger (level 13 elite) nearby" }, "nothing" })
    end)
  end)
end)

describe("A quest behind the route whose quest object is guarded", function()
  it(
    "is a risky side trip: the safe goal leaves it, the fast goal takes it unless grinding even mobs, counted at nine tenths of their rate, pays more",
    function()
      local fill, quests, position, range = ns.RouteFill, ns.Facade.Quests, api.PlayerWorldPosition, api.QuestGreenRange
      api.QuestGreenRange = function() return 5 end
      local warning
      local even, mobs = 100, ns.Mobs
      ns.Mobs = mobs or {}
      ns.RouteFill = {
        TTL = 10,
        EvenRate = function() return even end,
        Bar = function(rate) return rate end,
        Grind = function() return nil end,
        GrindAt = function() return nil end,
        Candidate = function(q, kind) return { questId = q, kind = kind, perMinute = 400, warning = warning } end,
      }
      ns.Facade.Quests =
        { Xp = function() return 0 end, Player = function() return nil end, Tag = function() return nil end }
      ns.Sources = setmetatable({
        Ask = function(_, port, query)
          return port == "QuestSource" and query == "Quest" and { value = { objectives = {} } } or nil
        end,
      }, { __index = registry })
      local at = 0
      api.PlayerWorldPosition = function() return at, 0, 1 end
      local function worth(goal, said)
        reset(13)
        ns.Plan:SetGoal(goal)
        at, warning = at + 1000, said
        local current = { value = stepFor("complete", 101) }
        local taken, why = Route:Worth(857, nil, current)
        return { taken, why.risky or false }
      end
      local GUARDED = "General Twinbraid is level 30 (+1)"
      local got = { worth("safe", GUARDED), worth("safe"), worth("fast", GUARDED) }
      even = 440
      got[4] = worth("fast")
      even = 450
      got[5] = worth("fast")
      ns.Mobs = mobs
      ns.RouteFill, ns.Facade.Quests, api.PlayerWorldPosition, api.QuestGreenRange, ns.Sources =
        fill, quests, position, range, registry
      ns.Plan:SetGoal("fast")
      expect(got).to_equal({ { false, true }, { true, false }, { true, true }, { true, false }, { false, false } })
    end
  )
end)
