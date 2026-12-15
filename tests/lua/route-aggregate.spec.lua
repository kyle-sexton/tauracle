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
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: addon/Tauracle/Features/Survival/Holds.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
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
-- loads: addon/Tauracle/Features/Route/Fill.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game, player = {}, {}
local function reset(level, class, race)
  game = { done = {}, log = {}, objectives = {}, level = level or 1, xp = 0, accepted = {} }
  player = { class = class or "DRUID", race = race or "Tauren", faction = "Horde", map = 1413 }
end
reset()
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return player.class end
api.PlayerRaceFile = function() return player.race end
api.PlayerFaction = function() return player.faction end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return game.level end
api.PlayerXP = function() return game.xp, 1000 end
api.IsQuestCompleted = function(q) return game.done[q] == true end
api.IsQuestInLog = function(q) return game.log[q] == true end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function(q, i) return game.objectives[q .. ":" .. i] == true end
api.QuestObjectiveCount = function(q)
  if not game.log[q] then return nil end
  return (game.counts or {})[q] or 0
end
api.MapPosFromWorld = function() return nil end
api.MapSize = function() return 1000, 1000 end
api.QuestObjectives = function() return {} end
api.QuestLogIds = function() return {} end
api.KnownSpell = function(id) return player.knows == id end
api.MapName = function() return nil end
api.PlayerMapPosition = function() return player.map, 0.5, 0.5 end
local continents = { [1413] = 1414, [1442] = 1414, [1439] = 1414, [1411] = 1414, [1429] = 1415 }
api.MapContinent = function(uiMapId) return continents[uiMapId] end
api.MapZone = function(uiMapId) return uiMapId end
api.MapToWorld = function() return nil end
api.Print = function() end
ns.Notices = { Say = function() end }
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end

TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Aggregate)
registry:Register(ns.SourceAdapters.RestedXP)
local pays = {}
registry:Register({ id = "Pay", trust = "verified", probe = function() return true end,
  provides = { QuestSource = { Xp = function(_, q) return pays[q] ~= false and { xp = pays[q] or 20000, level = 60 } or nil end } } })
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route
local Port = ns.RoutePort

local function act(step)
  local ctx = Route:Context()
  if not ns.RouteFilter.Applies(step.filter, ctx) then return end
  for _, e in ipairs(step.elements) do
    if e.kind == "accept" then
      game.log[e.questId] = true
      game.accepted[e.questId] = true
    elseif e.kind == "complete" then
      game.objectives[e.questId .. ":" .. (e.objective or 1)] = true
    elseif e.kind == "turnin" then
      game.log[e.questId] = nil
      game.done[e.questId] = true
    end
  end
end

describe("Aggregate adapter", function()
  it("probes the generated aggregate route for the player's faction", function()
    local ok, detail = ns.SourceAdapters.Aggregate.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("guides=2 steps=28 asOf=2026-11-19")
  end)

  it("gives the faction's steps band by band, each an aggregate step with its band's levels", function()
    local steps = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1413 })
    expect(#steps).to_equal(28 + 59)
    expect({ steps[1].id, steps[1].guide, steps[1].variant, steps[1].first, steps[1].top }).to_equal({ "10-17 The Barrens#1", "10-17 The Barrens", "aggregate", 10, 17 })
    expect(steps[26].guide).to_equal("18-21 Stonetalon Mountains")
    expect(steps[25].guide).to_equal("10-17 The Barrens")
    local alliance = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Alliance", uiMapId = 1439 })
    expect(#alliance).to_equal(3 + 8 + 59)
    expect(alliance[1].guide).to_equal("10-16 Darkshore")
  end)

  it("ends the walk in one grind step per level, after every guide, with no band", function()
    local steps = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1413 })
    local first, last = steps[29], steps[#steps]
    expect({ first.id, first.guide, first.variant, first.top, first.text }).to_equal({ "Grind#2", "Grind", "aggregate", nil, "Grind to level 2" })
    expect(first.elements).to_equal({ { kind = "xp", level = 2, text = "Grind to level 2" } })
    expect(last.id).to_equal("Grind#60")
  end)

  it("puts the guides of bands the player has reached on his continent before those elsewhere, later bands after", function()
    local saved = ns.GeneratedAggregate
    local function guide(name, from, uiMapId) return { name = name, from = from, to = from + 2, uiMapId = uiMapId, steps = { { elements = {}, guards = {}, warnings = {} } } } end
    ns.GeneratedAggregate = { factions = { Horde = {
      guide("28-29 Hillsbrad", 28, 1424), guide("30-32 Arathi", 30, 1417), guide("30-32 Barrens", 30, 1413), guide("33-34 Desolace", 33, 1443),
    } } }
    continents[1424], continents[1443], continents[1417], continents[1446] = 1415, 1414, 1415, 1414
    local order, seen = {}, {}
    for _, step in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1446, level = 30 })) do
      if step.guide ~= "Grind" and not seen[step.guide] then order[#order + 1], seen[step.guide] = step.guide, true end
    end
    continents[1446] = nil
    ns.GeneratedAggregate = saved
    expect(order).to_equal({ "30-32 Barrens", "28-29 Hillsbrad", "30-32 Arathi", "33-34 Desolace" })
  end)

  it("puts the guides of bands not reached on another continent after every band on the player's continent, marked away, and marks those on it near", function()
    local saved = ns.GeneratedAggregate
    local function guide(name, from, uiMapId) return { name = name, from = from, to = from + 2, uiMapId = uiMapId, steps = { { elements = {}, guards = {}, warnings = {} } } } end
    ns.GeneratedAggregate = { factions = { Horde = {
      guide("30-32 Arathi", 30, 1417), guide("30-32 Barrens", 30, 1413), guide("33-34 Hillsbrad", 33, 1424), guide("35-37 Desolace", 35, 1443),
    } } }
    continents[1424], continents[1443], continents[1417], continents[1446] = 1415, 1414, 1415, 1414
    local order, away, near, seen = {}, {}, {}, {}
    for _, step in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1446, level = 30 })) do
      if step.guide ~= "Grind" and not seen[step.guide] then
        order[#order + 1], seen[step.guide] = step.guide, true
        if step.away then away[#away + 1] = step.guide end
        if step.near then near[#near + 1] = step.guide end
      end
    end
    continents[1446] = nil
    ns.GeneratedAggregate = saved
    expect(order).to_equal({ "30-32 Barrens", "30-32 Arathi", "35-37 Desolace", "33-34 Hillsbrad" })
    expect(away).to_equal({ "33-34 Hillsbrad" })
    expect(near).to_equal({ "30-32 Barrens", "35-37 Desolace" })
  end)

  it("marks only the player's own zone near where his continent is unknown (no map, or a map with no continent), so held work elsewhere never holds the walk back", function()
    local saved = ns.GeneratedAggregate
    local function guide(name, from, uiMapId) return { name = name, from = from, to = from + 2, uiMapId = uiMapId, steps = { { elements = {}, guards = {}, warnings = {} } } } end
    ns.GeneratedAggregate = { factions = { Horde = { guide("30-32 Barrens", 30, 1413), guide("33-34 Riverglades", 33, 2548), guide("35-37 Desolace", 35, 1443) } } }
    continents[1443] = 1414
    local function marks(uiMapId)
      local near, away = 0, {}
      for _, step in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = uiMapId, level = 30 })) do
        if step.near then near = near + 1 end
        if step.away then away[#away + 1] = step.guide end
      end
      return near, away
    end
    local inRiverglades, awayThere = marks(2548)
    local nowhere, awayNowhere = marks(nil)
    local _, awayFromBarrens = marks(1413)
    ns.GeneratedAggregate = saved
    expect({ inRiverglades, nowhere }).to_equal({ 1, 0 })
    expect(awayThere).to_equal({ "35-37 Desolace" })
    expect(awayNowhere).to_equal({ "33-34 Riverglades", "35-37 Desolace" })
    expect(awayFromBarrens).to_equal({ "33-34 Riverglades" })
  end)

  it("puts the zone the player stands in first inside a band, then zones on the player's continent", function()
    local saved = ns.GeneratedAggregate
    local function guide(name, uiMapId) return { name = name, from = 10, to = 16, uiMapId = uiMapId, steps = { { elements = {}, guards = {}, warnings = {} } } } end
    ns.GeneratedAggregate = { factions = { Alliance = {
      guide("10-16 Westfall", 1436), guide("10-16 Loch Modan", 1432), guide("10-16 Darkshore", 1439), { name = "17-19 Ashenvale", from = 17, to = 19, uiMapId = 1440, steps = {} },
    } } }
    continents[1436], continents[1432], continents[1440] = 1415, 1415, 1414
    local source = ns.SourceAdapters.Aggregate.provides.RouteSource
    local function guidesFrom(uiMapId)
      local order = {}
      for _, step in ipairs(source:StepsFor({ faction = "Alliance", uiMapId = uiMapId })) do
        if step.guide ~= "Grind" then order[#order + 1] = step.guide end
      end
      return order
    end
    local fromDurotar, fromLoch = guidesFrom(1411), guidesFrom(1432)
    ns.GeneratedAggregate = saved
    expect(fromDurotar).to_equal({ "10-16 Darkshore", "10-16 Westfall", "10-16 Loch Modan" })
    expect(fromLoch).to_equal({ "10-16 Loch Modan", "10-16 Westfall", "10-16 Darkshore" })
  end)

  local function abilityWalk(level)
    local saved = ns.GeneratedAggregate
    local function at(id, ability) return { id = id, ability = ability, elements = { { kind = "accept", questId = id } }, guards = {}, warnings = {} } end
    ns.GeneratedAggregate = { factions = { Horde = {
      { name = "1-9 The Barrens", from = 1, to = 9, uiMapId = 1413, steps = { at(9), at(10, true) } },
      { name = "10-17 The Barrens", from = 10, to = 17, uiMapId = 1413, steps = { at(1), at(2) } },
      { name = "10-17 Durotar", from = 10, to = 17, uiMapId = 1411, steps = { at(3), at(4, true) } },
      { name = "10-17 Silverpine Forest", from = 10, to = 17, uiMapId = 1421, steps = { at(5, true), at(6) } },
      { name = "18-21 Ashenvale", from = 18, to = 21, uiMapId = 1440, steps = { at(8, true) } },
    } } }
    continents[1421], continents[1440] = 1415, 1414
    local ok, steps = pcall(function()
      return ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1413, level = level })
    end)
    continents[1421], continents[1440] = nil, nil
    ns.GeneratedAggregate = saved
    assert(ok, steps)
    local order, tops = {}, {}
    for _, step in ipairs(steps) do
      if step.guide ~= "Grind" then order[#order + 1], tops[#tops + 1] = step.elements[1].questId, step.top end
    end
    return order, tops
  end

  it("walks the ability steps of bands reached on the player's continent first, until 5 levels past their band, then the zone's outlevelled guide", function()
    local order, tops = abilityWalk(12)
    expect(order).to_equal({ 10, 4, 9, 1, 2, 3, 5, 6, 8 })
    expect(tops).to_equal({ 14, 22, 9, 17, 17, 17, 17, 17, 21 })
  end)

  it("keeps an ability step of the zone's outlevelled guide with that guide once it is 5 levels past the band", function()
    local order, tops = abilityWalk(15)
    expect(order).to_equal({ 4, 9, 10, 1, 2, 3, 5, 6, 8 })
    expect(tops).to_equal({ 22, 9, 9, 17, 17, 17, 17, 17, 21 })
  end)

  it("leaves an outlevelled ability step elsewhere in its guide with its band's top", function()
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
    local function at(id, chain) return { ability = chain ~= nil or nil, chain = chain, elements = { { kind = "accept", questId = id } }, guards = {}, warnings = {} } end
    return { factions = { Horde = {
      { name = "10-17 The Barrens", from = 10, to = 17, uiMapId = 1413, steps = { at(1), at(2) } },
      { name = "10-17 Silverpine Forest", from = 10, to = 17, uiMapId = 1421, steps = { at(5, { 5, 7 }), at(6) } },
      { name = "10-17 Durotar", from = 10, to = 17, uiMapId = 1411, steps = { at(3) } },
    } } }
  end

  local function routeState(done, log, level)
    return {
      Level = function() return level end,
      Complete = function() return false end,
      Objective = function() return false end,
      Done = function(_, q) return (done or {})[q] == true end,
      InLog = function(_, q) return (log or {})[q] == true end,
    }
  end

  local function chainSteps(route, level, state)
    local saved = ns.GeneratedAggregate
    ns.GeneratedAggregate = route
    continents[1421] = 1415
    local ok, steps = pcall(function()
      return ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1413, level = level, state = state })
    end)
    continents[1421] = nil
    ns.GeneratedAggregate = saved
    assert(ok, steps)
    local order, top = {}, nil
    for _, step in ipairs(steps) do
      if step.guide ~= "Grind" then order[#order + 1] = step.elements[1].questId end
      if step.elements[1].questId == 5 then top = step.top end
    end
    return order, top
  end

  local function chainWalk(level, done, log) return chainSteps(chainRoute(), level, routeState(done, log, level)) end

  it("walks an ability step on another continent before a nearer zone, its top 5 levels past its band, once an earlier quest of its chain is turned in and his own zone has no work", function()
    local order, top = chainWalk(12, { [7] = true, [1] = true, [2] = true })
    expect({ order[1], top }).to_equal({ 5, 22 })
    expect(chainWalk(12, { [7] = true })[1]).to_equal(1)
  end)

  it("walks an ability step on another continent before a nearer zone while a quest of its chain is in the log", function()
    expect(chainWalk(12, { [1] = true, [2] = true }, { [7] = true })[1]).to_equal(5)
  end)

  it("keeps an ability step on another continent in its band while its chain is unbegun", function()
    local order, top = chainWalk(12)
    expect(order).to_equal({ 1, 2, 3, 5, 6 })
    expect(top).to_equal(17)
  end)

  it("walks an ability step on another continent before a nearer zone, its chain unbegun, from its band's last level on, so a continent with work enough never outlevels it", function()
    local order, top = chainWalk(17, { [1] = true, [2] = true })
    expect({ order[1], top }).to_equal({ 5, 22 })
    expect((chainWalk(16))).to_equal({ 1, 2, 3, 5, 6 })
  end)

  it("walks an unbegun ability step on another continent before a nearer zone when no other quest teaches its lesson, until 5 levels past its band", function()
    local route = chainRoute()
    route.factions.Horde[2].steps[1].sole = true
    local order, top = chainSteps(route, 12, routeState({ [1] = true, [2] = true }, nil, 12))
    expect({ order[1], top }).to_equal({ 5, 22 })
    route = chainRoute()
    route.factions.Horde[2].steps[1].sole = true
    order, top = chainSteps(route, 23, routeState(nil, nil, 23))
    expect(order).to_equal({ 1, 2, 3, 5, 6 })
    expect(top).to_equal(17)
  end)

  it("keeps a begun chain's step on another continent in its band, with its band's top, once the player is 5 levels past it", function()
    local order, top = chainWalk(23, { [7] = true })
    expect(order).to_equal({ 1, 2, 3, 5, 6 })
    expect(top).to_equal(17)
  end)

  it("reads the game's quest log when the context carries no route state", function()
    reset(12)
    game.done = { [7] = true }
    local order = chainSteps(chainRoute(), 12, nil)
    reset()
    expect(order).to_equal({ 5, 1, 2, 3, 6 })
  end)

  it("walks a chain step once its chain begins and the step it leads with closes, before the rest of that zone, on the same route data and level", function()
    local function after(begins)
      local route, done, log = chainRoute(), { [1] = true, [2] = true }, {}
      local more = route.factions.Horde[3].steps
      for q = 8, 10 do more[#more + 1] = { elements = { { kind = "accept", questId = q } }, guards = {}, warnings = {} } end
      local state = routeState(done, log, 12)
      local first = chainSteps(route, 12, state)[1]
      log[7] = begins
      local kept = chainSteps(route, 12, state)[1]
      done[3] = true
      return { first, kept, chainSteps(route, 12, state)[1] }
    end
    expect(after(true)).to_equal({ 3, 3, 5 })
    expect(after(nil)).to_equal({ 3, 3, 8 })
  end)

  local BARRENS, DUROTAR, ASHENVALE, DARKSHORE, SILVERPINE, STONETALON = 1413, 1411, 1440, 1439, 1421, 1442
  local ZONE_YARDS = 1000
  local ORIGIN = { [BARRENS] = { x = 0, instance = 1 }, [DUROTAR] = { x = 1000, instance = 1 }, [ASHENVALE] = { x = 3000, instance = 1 },
    [DARKSHORE] = { x = 9000, instance = 1 }, [SILVERPINE] = { x = 0, instance = 0 } }
  local ROUND = { [BARRENS] = 1414, [DUROTAR] = 1414, [ASHENVALE] = 1414, [DARKSHORE] = 1414, [SILVERPINE] = 1415 }

  local function at(kind, q, uiMapId, x, more)
    local step = { elements = { { kind = kind, questId = q, objective = kind == "complete" and 1 or nil } }, guards = {}, warnings = {}, point = { uiMapId = uiMapId, zx = x, zy = 0.5 } }
    for k, v in pairs(more or {}) do step[k] = v end
    return step
  end

  local function band(from, to, uiMapId, steps) return { name = from .. "-" .. to .. " " .. uiMapId, from = from, to = to, uiMapId = uiMapId, steps = steps } end

  local function planned(guides, player, body)
    local route, toWorld = ns.GeneratedAggregate, api.MapToWorld
    local known = {}
    for id, c in pairs(ROUND) do known[id], continents[id] = continents[id] or false, c end
    ns.GeneratedAggregate = { factions = { Horde = guides } }
    api.MapToWorld = function(uiMapId, x, y) local p = ORIGIN[uiMapId] if not p then return nil end return p.x + ZONE_YARDS * x, ZONE_YARDS * y, p.instance end
    player.log, player.done, player.grey, player.complete, player.held = player.log or {}, player.done or {}, player.grey or {}, player.complete or {}, player.held or {}
    local st = routeState(player.done, player.log)
    st.Level = function() return player.level end
    st.Complete = function(_, q) return player.complete[q] == true end
    st.Objective = st.Complete
    st.Held = function(_, q) return player.held[q] end
    st.GreyAt = function(_, q, level) return player.grey[q] ~= nil and level >= player.grey[q] end
    st.HoldLimit = function() return player.limit end
    local function steps()
      local ctx = { faction = "Horde", uiMapId = player.uiMapId, x = player.x or 0.5, y = 0.5, level = player.level, state = st }
      return ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor(ctx), ctx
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
    for id, c in pairs(known) do continents[id] = c or nil end
    ns.GeneratedAggregate, api.MapToWorld = route, toWorld
    assert(ok, err)
  end

  it("walks every open step of the player's zone first, nearest first, whatever band it is from, up to 3 levels ahead", function()
    planned({
      band(28, 30, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }),
      band(30, 32, BARRENS, { at("accept", 2, BARRENS, 0.1), at("accept", 3, BARRENS, 0.6) }),
      band(33, 35, BARRENS, { at("accept", 4, BARRENS, 0.7) }),
      band(34, 35, BARRENS, { at("accept", 5, BARRENS, 0.5) }),
    }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(open)
      expect(open(4)).to_equal({ "accept 3", "accept 4", "accept 2", "accept 1" })
    end)
  end)

  it("goes next to the zone whose quests pay most over grinding for the time they take, the trip counted to 15 minutes, and stays to grind when none does", function()
    local silverpine = {}
    for q = 1, 6 do pays[q] = 5000 end
    for q = 10, 14 do silverpine[#silverpine + 1] = at("accept", q, SILVERPINE, 0.5) end
    planned({
      band(30, 32, DARKSHORE, { at("accept", 1, DARKSHORE, 0.5), at("accept", 2, DARKSHORE, 0.5), at("accept", 3, DARKSHORE, 0.5) }),
      band(30, 32, ASHENVALE, { at("accept", 4, ASHENVALE, 0.5), at("accept", 5, ASHENVALE, 0.5) }),
      band(30, 32, SILVERPINE, silverpine),
      band(30, 32, DUROTAR, { at("accept", 6, DUROTAR, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }) }),
    }, { level = 30, uiMapId = BARRENS }, function(open, player)
      expect(open(1)).to_equal({ "accept 10" })
      for q = 10, 14 do player.done[q] = true end
      expect(open(1)).to_equal({ "accept 4" })
      player.done[4], player.done[5] = true, true
      expect(open(1)).to_equal({ "accept 1" })
      for q = 1, 3 do pays[q] = 900 end
      player.level = 31
      player.done[1] = true
      expect(open(1)).to_equal({ "xp 32" })
    end)
    for q = 1, 6 do pays[q] = nil end
  end)

  it("leaves an accept whose quest also needs a zone with no open step until after the grind steps, unless it is an ability quest's", function()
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
    planned(guides({ ability = true, chain = { 2 } }), { level = 30, uiMapId = BARRENS, done = { [3] = true } }, function(open)
      expect(open(2)).to_equal({ "accept 2", "accept 1" })
    end)
  end)

  it("leaves an accept the threat check holds until after the grind steps, makes no trip for it nor for a quest that needs its zone, and still walks an ability quest's", function()
    local guides = function(ability)
      local ashenvale = { at("turnin", 2, ASHENVALE, 0.5) }
      for q = 10, 17 do ashenvale[#ashenvale + 1] = at("accept", q, ASHENVALE, 0.5, q == 17 and ability or nil) end
      return { band(30, 32, ASHENVALE, ashenvale), band(30, 32, DUROTAR, { at("accept", 1, DUROTAR, 0.5), at("accept", 2, DUROTAR, 0.1) }) }
    end
    local held = {}
    for q = 10, 17 do held[q] = 32 end
    pays[1], pays[2] = 4000, 4000
    planned(guides(), { level = 30, uiMapId = BARRENS, held = held }, function(open)
      local list = open(40)
      expect({ list[1], list[2] }).to_equal({ "accept 1", "xp 31" })
      local last = {}
      for i = #list - 8, #list do last[#last + 1] = list[i] end
      table.sort(last)
      expect(last).to_equal({ "accept 10", "accept 11", "accept 12", "accept 13", "accept 14", "accept 15", "accept 16", "accept 17", "accept 2" })
    end)
    planned(guides(), { level = 30, uiMapId = BARRENS }, function(open)
      expect(open(1)).to_equal({ "accept 10" })
    end)
    planned(guides({ ability = true, chain = { 17 } }), { level = 30, uiMapId = BARRENS, held = held }, function(open)
      expect(open(1)).to_equal({ "accept 17" })
    end)
    pays[1], pays[2] = nil, nil
  end)

  it("walks the objective of a quest in the log at once, whether or not the zone it is handed in has an open step", function()
    planned({
      band(30, 32, BARRENS, { at("complete", 1, BARRENS, 0.5) }),
      band(30, 32, ASHENVALE, { at("turnin", 1, ASHENVALE, 0.5) }),
    }, { level = 30, uiMapId = BARRENS, log = { [1] = true } }, function(open)
      expect(open(2)).to_equal({ "complete 1", "xp 31" })
    end)
  end)

  it("crosses for no band of the next 3 levels, only for one he has reached", function()
    local guides = function(from)
      local silverpine = {}
      for q = 10, 14 do silverpine[#silverpine + 1] = at("accept", q, SILVERPINE, 0.5) end
      return { band(30, 32, DARKSHORE, { at("accept", 1, DARKSHORE, 0.5) }), band(from, 35, SILVERPINE, silverpine) }
    end
    planned(guides(31), { level = 30, uiMapId = BARRENS }, function(open)
      expect(open(1)).to_equal({ "accept 1" })
    end)
    planned(guides(30), { level = 30, uiMapId = BARRENS }, function(open)
      expect(open(1)).to_equal({ "accept 10" })
    end)
  end)

  it("takes his own zone before one with more open steps where the map gives no distance, but not before the step it leads with", function()
    planned({
      band(30, 32, ASHENVALE, { at("accept", 2, ASHENVALE, 0.5), at("accept", 3, ASHENVALE, 0.5) }),
      band(30, 32, STONETALON, { at("accept", 1, STONETALON, 0.5) }),
    }, { level = 30, uiMapId = STONETALON }, function(open)
      expect(open(1)).to_equal({ "accept 1" })
    end)
    planned({
      band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }) }),
      band(30, 32, ASHENVALE, { at("accept", 2, ASHENVALE, 0.5) }),
    }, { level = 30, uiMapId = DUROTAR }, function(open, player)
      expect(open(1)).to_equal({ "accept 2" })
      player.uiMapId, player.done[7] = BARRENS, true
      expect(open(1)).to_equal({ "accept 2" })
    end)
  end)

  it("does the work of a quest in the log that turns grey within 3 levels first in his zone, then in another before any new quest", function()
    local guides = {
      band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("complete", 2, BARRENS, 0.9) }),
      band(24, 26, ASHENVALE, { at("complete", 3, ASHENVALE, 0.5) }),
      band(30, 32, DUROTAR, { at("accept", 4, DUROTAR, 0.5) }),
    }
    planned(guides, { level = 29, uiMapId = BARRENS, log = { [2] = true, [3] = true }, grey = { [2] = 33, [3] = 33 } }, function(open)
      expect(open(2)).to_equal({ "accept 1", "complete 2" })
    end)
    planned(guides, { level = 30, uiMapId = BARRENS, log = { [2] = true, [3] = true }, grey = { [2] = 33, [3] = 34 } }, function(open)
      expect(open(2)).to_equal({ "complete 2", "accept 1" })
    end)
    planned(guides, { level = 30, uiMapId = BARRENS, done = { [1] = true, [2] = true }, log = { [3] = true }, grey = { [3] = 33 } }, function(open)
      expect(open(1)).to_equal({ "complete 3" })
    end)
    planned(guides, { level = 30, uiMapId = BARRENS, done = { [1] = true, [2] = true }, log = { [3] = true }, grey = { [3] = 34 } }, function(open)
      pays[3] = 100
      local first = open(1)
      pays[3] = nil
      expect(first).to_equal({ "accept 4" })
    end)
  end)

  it("takes a quest whose pay the data does not know where he stands", function()
    pays[1] = false
    planned({ band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5) }) }, { level = 30, uiMapId = BARRENS }, function(open)
      local first = open(1)
      pays[1] = nil
      expect(first).to_equal({ "accept 1" })
    end)
  end)

  it("goes to a mount quest before any other zone, whatever it pays, and not back for its unfinished work", function()
    local guides = {
      band(30, 32, DUROTAR, { at("accept", 1, DUROTAR, 0.5) }),
      band(30, 32, SILVERPINE, { at("accept", 2, SILVERPINE, 0.5, { mount = true }), at("complete", 2, SILVERPINE, 0.5, { mount = true }) }),
    }
    pays[2] = 0
    planned(guides, { level = 30, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 2" }) end)
    planned(guides, { level = 30, uiMapId = BARRENS, log = { [2] = true } }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
    pays[2] = nil
  end)

  it("leaves the zone he is in for an ability quest once its band is over or it is about to turn grey, not before", function()
    local guides = {
      band(10, 17, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5, { ability = true, sole = true }) }),
      band(10, 30, BARRENS, { at("accept", 2, BARRENS, 0.5) }),
    }
    planned(guides, { level = 16, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 2" }) end)
    planned(guides, { level = 17, uiMapId = BARRENS }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
    planned(guides, { level = 14, uiMapId = BARRENS, grey = { [1] = 17 } }, function(open) expect(open(1)).to_equal({ "accept 1" }) end)
  end)

  it("stays to grind only where there is a camp, and plans again when the quest log changes", function()
    local logIds, saved = {}, api.QuestLogIds
    api.QuestLogIds = function() return logIds end
    pays[1] = 100
    planned({ band(30, 32, DUROTAR, { at("accept", 1, DUROTAR, 0.5), at("accept", 2, DUROTAR, 0.2, { guards = { { kind = "anyTurnedIn", questIds = { 7 } } } }) }) },
      { level = 30, uiMapId = BARRENS }, function(open, player, steps)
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

  it("goes to a zone with three quests or more, follow-ups counted, instead of a grind of more than 40 kills", function()
    local chain = { at("accept", 1, DUROTAR, 0.5) }
    for q = 2, 3 do chain[q] = at("accept", q, DUROTAR, 0.5, { guards = { { kind = "anyTurnedIn", questIds = { 1 } } } }) end
    local function first(steps, into)
      for q = 1, 3 do pays[q] = 100 end
      local out
      planned({ band(30, 32, DUROTAR, steps) }, { level = 30, uiMapId = BARRENS }, function(open, player, run)
        local st = select(2, run()).state
        st.CampHere, st.Xp = function() return true end, function() return into, 55100 end
        player.level = 31
        out = open(1)[1]
      end)
      for q = 1, 3 do pays[q] = nil end
      return out
    end
    expect({ first(chain, 0), first(chain, 54000), first({ chain[1] }, 0) }).to_equal({ "accept 1", "xp 32", "xp 32" })
  end)

  local function farZone(uiMapId, count, player, body)
    local list = {}
    for q = 1, count do list[q], pays[q] = at("accept", q, uiMapId, 0.4 + q / 10), 100 end
    pays[9] = 100
    local ok, err = pcall(planned, { band(33, 36, uiMapId, list), band(30, 32, ASHENVALE, { at("accept", 9, ASHENVALE, 0.5) }) }, player, function(open, p, run)
      local st = select(2, run()).state
      st.CampHere, st.CampNear = function() return p.camp ~= false end, function() return true end
      st.Xp = function() return p.into or 0, 55100 end
      p.level = 31
      body(open, p, run)
    end)
    pays[9] = nil
    for q = 1, count do pays[q] = nil end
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

  it("grinds out a level that is 40 kills or fewer away rather than cross the sea, camp on the map or near it", function()
    for _, camp in ipairs({ true, false }) do
      farZone(SILVERPINE, 2, { uiMapId = BARRENS, into = 54000, camp = camp, done = { [9] = true } }, function(open)
        expect(tostring(camp) .. open(1)[1]).to_equal(tostring(camp) .. "xp 32")
      end)
    end
  end)

  it("drops a lead it chose while another source led", function()
    planned({ band(28, 32, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }), band(28, 32, BARRENS, { at("accept", 2, BARRENS, 0.5) }) },
      { level = 30, uiMapId = ASHENVALE }, function(_, player, steps)
        local source = ns.SourceAdapters.Aggregate.provides.RouteSource
        local ctx = select(2, steps())
        local function lead(uiMapId, led)
          ctx.uiMapId, ctx.led = uiMapId, led
          return ns.RoutePort.Current(source:StepsFor(ctx), ctx, ctx.state).elements[1].questId
        end
        expect({ lead(ASHENVALE, "RestedXP"), lead(BARRENS, "RestedXP"), lead(ASHENVALE, "Aggregate") }).to_equal({ 1, 2, 2 })
      end)
  end)

  it("goes on to the stop saved before a reload", function()
    planned({ band(28, 32, ASHENVALE, { at("accept", 1, ASHENVALE, 0.5) }), band(28, 32, BARRENS, { at("accept", 2, BARRENS, 0.5) }) },
      { level = 30, uiMapId = ASHENVALE }, function(_, player, steps)
        local source = ns.SourceAdapters.Aggregate.provides.RouteSource
        local ctx = select(2, steps())
        local function lead(uiMapId, saved)
          ctx.uiMapId, ctx.led, ctx.lead = uiMapId, "none", saved
          ns.GeneratedAggregate = { factions = ns.GeneratedAggregate.factions }
          return ns.RoutePort.Current(source:StepsFor(ctx), ctx, ctx.state)
        end
        local first = ns.RoutePort.LeadKey(lead(ASHENVALE))
        expect({ lead(BARRENS).elements[1].questId, lead(BARRENS, first).elements[1].questId, lead(BARRENS, "gone").elements[1].questId }).to_equal({ 2, 1, 2 })
      end)
  end)

  it("keeps the stop saved before a login while the quest log is unread, and goes on to it once the log arrives", function()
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
    for _, fn in ipairs(timers) do fn() end
    ns.Plan:Character().route = nil
    reset()
    assert(ok, out)
    expect(out).to_equal({ "10-17 The Barrens#1", saved, "10-17 The Barrens#5" })
  end)

  it("takes no quest that pays nothing, nor one that needs another zone and pays less than its trip or turns grey before he is back", function()
    local guides = {
      band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.6), at("accept", 3, BARRENS, 0.7), at("accept", 5, BARRENS, 0.8) }),
      band(30, 32, SILVERPINE, { at("turnin", 2, SILVERPINE, 0.5), at("turnin", 3, SILVERPINE, 0.5), at("accept", 4, SILVERPINE, 0.5) }),
    }
    pays[2], pays[5] = 500, 0
    planned(guides, { level = 30, uiMapId = BARRENS, grey = { [3] = 33 } }, function(open)
      local list = open(3)
      pays[2], pays[5] = nil, nil
      expect(list).to_equal({ "accept 1", "accept 4", "xp 31" })
    end)
  end)

  it("keeps its order, and the step it leads with, until that step closes: a step that comes nearer on the way is not taken in between", function()
    planned({ band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.2), at("accept", 2, BARRENS, 0.6), at("accept", 3, BARRENS, 0.9) }) },
      { level = 30, uiMapId = BARRENS, x = 0.5 }, function(open, player, steps)
        expect(open(3)).to_equal({ "accept 2", "accept 3", "accept 1" })
        local before = steps()
        player.x = 0.2
        expect(steps() == before).to_equal(true)
        player.level = 31
        expect(open(3)).to_equal({ "accept 2", "accept 3", "accept 1" })
        player.done[2] = true
        expect(open(2)).to_equal({ "accept 1", "accept 3" })
      end)
  end)

  it("keeps the step he crossed for in the lead once he lands, though its quest also needs a zone with no open step there", function()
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
  end)

  it("crosses for no accept the threat check holds, the way he would not walk to one on his own continent", function()
    planned({ band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5), at("accept", 3, SILVERPINE, 0.5) }) },
      { level = 48, uiMapId = BARRENS, held = { [1] = 52 } }, function(open)
        expect(open(2)).to_equal({ "accept 3", "xp 49" })
      end)
    planned({ band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5) }) },
      { level = 48, uiMapId = BARRENS, held = { [1] = 52 } }, function(open)
        expect(open(1)).to_equal({ "xp 49" })
      end)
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

  it("keeps its order while the client gives no map (a loading screen, a dungeon, a boat), until he levels or the step it leads with closes", function()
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
  end)

  it("plans again when the threat hold is turned off or on, or what it holds for changes", function()
    planned({ band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.6), at("accept", 3, BARRENS, 0.7) }) },
      { level = 30, uiMapId = BARRENS, x = 0.5, held = { [2] = 32 }, limit = 3 }, function(open, player)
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

  it("takes a guide's training step and profession step as known once a higher rank is in the spellbook, never from a lower one", function()
    local saved = { api.KnownSpell, api.SpellName, api.SpellSubtext, api.BookSpells }
    local book = { [3274] = { "First Aid", "Journeyman" }, [3029] = { "Claw", "Rank 2" } }
    local all = { [3273] = { "First Aid", "Apprentice" }, [7924] = { "First Aid", "Expert" }, [1082] = { "Claw", "Rank 1" }, [5201] = { "Claw", "Rank 3" } }
    local function row(id) return book[id] or all[id] or {} end
    api.KnownSpell = function(id) return book[id] ~= nil end
    api.SpellName = function(id) return row(id)[1] end
    api.SpellSubtext = function(id) return row(id)[2] end
    api.BookSpells = function()
      local out = {}
      for id, s in pairs(book) do out[#out + 1] = { id = id, name = s[1] } end
      return out
    end
    local st, got = Route:Context().state, {}
    for i, id in ipairs({ 3273, 3274, 7924, 1082, 3029, 5201 }) do got[i] = st:KnowsSpell(id) end
    api.KnownSpell, api.SpellName, api.SpellSubtext, api.BookSpells = saved[1], saved[2], saved[3], saved[4]
    expect(got).to_equal({ true, true, false, true, true, false })
  end)

  local function checking(st, player)
    player.known = {}
    st.HoldKnown = function(_, q) return player.known == nil or player.known[q] == true end
    st.CheckHolds = function() return player.known == nil end
  end

  it("keeps the step he is crossing for up while the threat checks of a new level run, never the grind", function()
    planned({ band(50, 50, SILVERPINE, { at("accept", 1, SILVERPINE, 0.5) }) }, { level = 48, uiMapId = BARRENS }, function(open, player, steps)
      expect(open(1)).to_equal({ "accept 1" })
      local _, ctx = steps()
      checking(ctx.state, player)
      player.level = 49
      expect(open(1)).to_equal({ "accept 1" })
      player.known = nil
      expect(open(1)).to_equal({ "accept 1" })
    end)
  end)

  it("keeps the step he leads with up while its own check runs, and shows none, not the grind, once that step closed", function()
    planned({ band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9) }) },
      { level = 30, uiMapId = BARRENS, x = 0.5 }, function(open, player, steps)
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
      end)
  end)

  it("leaves the live route, its order and its steps' levels, as they were when another level is previewed", function()
    planned({
      band(30, 32, BARRENS, { at("accept", 1, BARRENS, 0.5), at("accept", 2, BARRENS, 0.9, { ability = true, chain = { 2 } }) }),
      band(45, 47, SILVERPINE, { at("accept", 3, SILVERPINE, 0.5) }),
    }, { level = 30, uiMapId = BARRENS, x = 0.5 }, function(_, _, steps)
      local function marks(list)
        local out = {}
        for i, s in ipairs(list) do out[i] = table.concat({ s.id, tostring(s.top), tostring(s.away), tostring(s.near) }, " ") end
        return out
      end
      local before = steps()
      local was = marks(before)
      Route:Preview(45)
      expect(steps() == before).to_equal(true)
      expect(marks(steps())).to_equal(was)
    end)
  end)

  it("fails the probe when the aggregate route did not load", function()
    local saved = ns.GeneratedAggregate
    ns.GeneratedAggregate = nil
    local ok, detail = ns.SourceAdapters.Aggregate.probe()
    ns.GeneratedAggregate = saved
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
    local steps = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde" })
    local ctx, follow, oasis = Route:Context()
    for _, step in ipairs(steps) do
      local e = step.elements[1]
      if e.kind == "accept" and e.questId == 102 then follow = step end
      if e.kind == "accept" and e.questId == 116 then oasis = step end
    end
    local state = { Done = function(_, q) return game.done[q] == true end, InLog = function() return false end, Level = function() return 13 end }
    expect(Port.Applies(follow, ctx, state)).to_equal(false)
    game.done[101] = true
    expect(Port.Applies(follow, ctx, state)).to_equal(true)
    expect(Port.Applies(oasis, ctx, state)).to_equal(true)
    game.done[117] = true
    expect(Port.Applies(oasis, ctx, state)).to_equal(false)
  end)

  it("drops a quest whose rival is in the log, not only once the rival is turned in", function()
    local rival = { elements = { { kind = "accept", questId = 1521 } }, guards = { { kind = "noneTaken", questIds = { 1518 } } } }
    local log = {}
    local state = { Done = function() return false end, InLog = function(_, q) return log[q] == true end, Level = function() return 5 end }
    expect(Port.Applies(rival, Route:Context(), state)).to_equal(true)
    log[1518] = true
    expect(Port.Applies(rival, Route:Context(), state)).to_equal(false)
  end)
end)

describe("Aggregate walk rules", function()
  local function step(kind, questId, top, guards)
    return { id = kind .. questId, variant = "aggregate", top = top, elements = { { kind = kind, questId = questId } }, guards = guards or {}, warnings = {} }
  end
  local function walkState(level, s)
    return { Done = function(_, q) return s.done[q] == true end, InLog = function(_, q) return s.log[q] == true end,
      Complete = function(_, q) return s.complete[q] == true end, Objective = function() return false end,
      Objectives = function() return 1 end, Level = function() return level end, Standing = s.standing }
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
    expect(Port.Applies(step("accept", 5, 40, { friendly }), ctx, walkState(35, { done = {}, log = {}, complete = {} }))).to_equal(true)
  end)

  it("drops an accept once each lesson its chain leads to has been taught by one quest or another", function()
    local steps = { step("accept", 5, 40, { { kind = "lesson", taught = { { 5, 20 }, { 5, 21 } } } }), step("accept", 6, 40) }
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
    local steps = { here, { id = "Grind#36", variant = "aggregate", elements = { { kind = "xp", level = 36 } }, guards = {}, warnings = {} } }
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
    st.Complete = function(_, q) return s.complete[q] == true end
    st.Grey = s.grey
    return Port.Current(steps, ctx, st).id
  end

  it("runs ahead to another continent while nothing on his own waits on the threat check", function()
    expect(crossingWalk(1, { done = {}, log = {}, complete = {} })).to_equal("complete9")
    expect(crossingWalk(1, { done = { [9] = true }, log = {}, complete = {} })).to_equal("accept31")
  end)

  it("leaves work the threat check holds on his continent only for enough quests to hand in there, else grinds where he is", function()
    expect(crossingWalk(Port.AWAY_QUESTS - 1, { done = {}, log = {}, complete = {}, heldHere = 37 })).to_equal("Grind#36")
    expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = {}, complete = {}, heldHere = 37 })).to_equal("accept31")
  end)

  it("counts a quest in the log toward the crossing, and no quest whose objectives the threat check holds", function()
    expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = { [31] = true }, complete = {}, heldHere = 37 })).to_equal("accept32")
    local held = { [31] = 37 }
    expect(crossingWalk(Port.AWAY_QUESTS, { done = {}, log = {}, complete = {}, heldHere = 37, held = held })).to_equal("Grind#36")
    expect(crossingWalk(Port.AWAY_QUESTS + 1, { done = {}, log = {}, complete = {}, heldHere = 37, held = held })).to_equal("accept31")
  end)

  it("weighs only held work on his own continent: a quest held over there keeps no one home", function()
    expect(crossingWalk(2, { done = { [9] = true }, log = { [31] = true }, complete = {}, heldHere = nil, held = { [31] = 37 } })).to_equal("accept32")
  end)

  it("counts only turn-ins the walk can hand in there: not a filtered, uncounted or grey one", function()
    local held = { done = {}, log = {}, complete = {}, heldHere = 37 }
    local function turnin(q)
      return function(steps)
        for _, s in ipairs(steps) do
          if s.elements[1].kind == "turnin" and s.elements[1].questId == q then return s.elements[1] end
        end
      end
    end
    local function with(change)
      return function(steps) change(turnin(31)(steps)) end
    end
    expect(crossingWalk(Port.AWAY_QUESTS, held)).to_equal("accept31")
    expect(crossingWalk(Port.AWAY_QUESTS, held, with(function(e) e.noCount = true end))).to_equal("Grind#36")
    expect(crossingWalk(Port.AWAY_QUESTS, held, with(function(e) e.filter = "Warrior" end))).to_equal("Grind#36")
    local grey = { done = {}, log = { [31] = true }, complete = {}, heldHere = 37, grey = function(_, q) return q == 31 end }
    expect(crossingWalk(Port.AWAY_QUESTS, grey)).to_equal("Grind#36")
    grey.complete[31] = true
    expect(crossingWalk(Port.AWAY_QUESTS, grey)).to_equal("turnin31")
  end)

  it("decides the crossing once per route refresh, for the same steps, state and level", function()
    local steps = { { id = "here", near = true, variant = "aggregate", top = 40, elements = { { kind = "complete", questId = 9 } }, guards = {}, warnings = {} },
      { id = "away", away = true, variant = "aggregate", top = 40, elements = { { kind = "accept", questId = 31 } }, guards = {}, warnings = {} },
      { id = "Grind#36", variant = "aggregate", elements = { { kind = "xp", level = 36 } }, guards = {}, warnings = {} } }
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
    for q = 100, 120 do game.done[q] = true end
    local current = Route:Current()
    expect(current.provenance.sourceId).to_equal("Aggregate")
    expect(current.value.id).to_equal("Grind#20")
    expect(Route:View(current.value).text).to_equal("1000 xp to go - Grind to level 20")
  end)
end)

local function stepFor(kind, questId)
  for _, step in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde" })) do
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
          if m.id == id then return { id = id, name = m.name, minLevel = m.level, maxLevel = m.level, rank = m.rank, react = HOSTILE } end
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
        for _, s in ipairs(spawns) do if s.npcId == id then out[#out + 1] = s end end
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
    local step = { id = "x#1", variant = "standard", elements = { { kind = "fp", location = "Mojache", text = "Get the Camp Mojache flight path" } },
      guards = {}, warnings = {}, point = { uiMapId = 1413, zx = 0.5, zy = 0.2, space = "map" }, points = { { uiMapId = 1413, zx = 0.5, zy = 0.5, space = "map" } } }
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

  it("names the one creature the step sends the player to kill, listed at a spawn out of reach on its walk", function()
    local HOGGER = { kind = "creature", name = "Hogger", npcs = { 903 }, required = 1 }
    local CASES = {
      { HOGGER, { "Hogger (level 13 elite) nearby" } },
      { { kind = "creature", name = "Hogger", npcs = { 903 }, required = 8 }, "nothing" },
      { { kind = "item", npcs = { 903, 901 }, required = 1 }, "nothing" },
      { { kind = "object", npcs = { 903 }, required = 1 }, "nothing" },
      { HOGGER, "nothing", done = true },
    }
    local step, sources = stepFor("complete", 101), ns.Sources
    ns.Sources = { Ask = function(_, port, query, q)
      return port == "QuestSource" and query == "Quest" and CASES[q - 9000] and { value = { objectives = { CASES[q - 9000][1] } } } or nil
    end }
    local got, expected = {}, {}
    for i, c in ipairs(CASES) do
      local hunt = setmetatable({ elements = { { kind = "complete", questId = 9000 + i, objective = 1 } } }, { __index = step })
      reset(13)
      game.log[9000 + i], game.objectives[(9000 + i) .. ":1"] = true, c.done
      stand(at(step, 903, 160))
      got[i], expected[i] = careful(hunt) or "nothing", c[2]
    end
    ns.Sources = sources
    expect(got).to_equal(expected)
  end)

  it("judges two steps at one point each by the creature it sends the player to kill", function()
    local step, sources = stepFor("complete", 101), ns.Sources
    ns.Sources = { Ask = function(_, port, query, q)
      return port == "QuestSource" and query == "Quest" and q == 9000 and { value = { objectives = { { kind = "creature", npcs = { 903 }, required = 1 } } } } or nil
    end }
    local hunt = setmetatable({ elements = { { kind = "complete", questId = 9000, objective = 1 } } }, { __index = step })
    reset(13)
    game.log[9000] = true
    stand(at(step, 903, 160))
    local got = { careful(step) or "nothing", careful(hunt) or "nothing", careful(step) or "nothing" }
    ns.Sources = sources
    expect(got).to_equal({ "nothing", { "Hogger (level 13 elite) nearby" }, "nothing" })
  end)
end)

describe("A quest behind the route whose quest object is guarded", function()
  it("is a risky side trip: the safe goal leaves it, the fast goal takes it unless grinding even mobs, counted at nine tenths of their rate, pays more", function()
    local fill, quests, position, range = ns.RouteFill, ns.Facade.Quests, api.PlayerWorldPosition, api.QuestGreenRange
    api.QuestGreenRange = function() return 5 end
    local warning
    local even, mobs = 100, ns.Mobs
    ns.Mobs = mobs or {}
    ns.RouteFill = { TTL = 10, EvenRate = function() return even end, Bar = function(rate) return rate end, Grind = function() return nil end, GrindAt = function() return nil end, Candidate = function(q, kind) return { questId = q, kind = kind, perMinute = 400, warning = warning } end }
    ns.Facade.Quests = { Xp = function() return 0 end, Player = function() return nil end, Tag = function() return nil end }
    ns.Sources = setmetatable({ Ask = function(_, port, query) return port == "QuestSource" and query == "Quest" and { value = { objectives = {} } } or nil end }, { __index = registry })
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
    ns.RouteFill, ns.Facade.Quests, api.PlayerWorldPosition, api.QuestGreenRange, ns.Sources = fill, quests, position, range, registry
    ns.Plan:SetGoal("fast")
    expect(got).to_equal({ { false, true }, { true, false }, { true, true }, { true, false }, { false, false } })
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
    expect(entry.data).to_equal({ level = 13, count = 3, source = "Aggregate", variant = "aggregate",
      s1 = "10-17 The Barrens#1", s2 = "10-17 The Barrens#2", s3 = upcoming[3].step.id })
    expect(game.level).to_equal(1)
  end)

  it("journals no steps past the end of every route", function()
    local upcoming = Route:Preview(60)
    expect(#upcoming).to_equal(0)
    expect(TauracleJournal.entries[#TauracleJournal.entries].data).to_equal({ level = 60, count = 0, source = "none", variant = "none" })
  end)
end)
