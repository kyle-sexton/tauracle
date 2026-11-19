-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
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
api.MapPosFromWorld = function() return nil end
api.MapName = function() return nil end
api.PlayerMapPosition = function() return player.map, 0.5, 0.5 end
local continents = { [1413] = 1414, [1442] = 1414, [1439] = 1414, [1411] = 1414, [1429] = 1415 }
api.MapContinent = function(uiMapId) return continents[uiMapId] end
api.Print = function() end
ns.Notices = { Say = function() end }
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end

TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
-- Registered in sorted id order, as Core/Bootstrap.lua does: Aggregate before RestedXP.
registry:Register(ns.SourceAdapters.Aggregate)
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route
local Port = ns.RoutePort

-- Does what a step asks: accepts, finishes objectives, turns in; never anything a filter excludes.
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
    expect(detail).to_equal("guides=2 steps=26 asOf=2026-11-19")
  end)

  it("gives the faction's steps band by band, each an aggregate step with its band's levels", function()
    local steps = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde", uiMapId = 1413 })
    expect(#steps).to_equal(26)
    expect({ steps[1].id, steps[1].guide, steps[1].variant, steps[1].first, steps[1].top }).to_equal({ "10-17 The Barrens#1", "10-17 The Barrens", "aggregate", 10, 17 })
    expect(steps[24].guide).to_equal("18-21 Stonetalon Mountains")
    expect(steps[23].guide).to_equal("10-17 The Barrens")
    local alliance = ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Alliance", uiMapId = 1439 })
    expect(#alliance).to_equal(3)
    expect(alliance[1].guide).to_equal("10-16 Darkshore")
  end)

  it("puts the zone the player stands in first inside a band, then zones on the player's continent", function()
    local saved = ns.GeneratedAggregate
    local function guide(name, uiMapId) return { name = name, from = 10, to = 16, uiMapId = uiMapId, steps = { { elements = {}, guards = {}, warnings = {} } } } end
    ns.GeneratedAggregate = { factions = { Alliance = {
      guide("10-16 Westfall", 1436), guide("10-16 Loch Modan", 1432), guide("10-16 Darkshore", 1439), { name = "17-19 Ashenvale", from = 17, to = 19, uiMapId = 1440, steps = {} },
    } } }
    continents[1436], continents[1432], continents[1440] = 1415, 1415, 1414
    local source = ns.SourceAdapters.Aggregate.provides.RouteSource
    local order = {}
    for _, step in ipairs(source:StepsFor({ faction = "Alliance", uiMapId = 1411 })) do order[#order + 1] = step.guide end
    expect(order).to_equal({ "10-16 Darkshore", "10-16 Westfall", "10-16 Loch Modan" })
    order = {}
    for _, step in ipairs(source:StepsFor({ faction = "Alliance", uiMapId = 1432 })) do order[#order + 1] = step.guide end
    expect(order).to_equal({ "10-16 Loch Modan", "10-16 Westfall", "10-16 Darkshore" })
    ns.GeneratedAggregate = saved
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
end)

describe("Aggregate warnings", function()
  local function stepFor(kind, questId)
    for _, step in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor({ faction = "Horde" })) do
      if step.elements[1].kind == kind and step.elements[1].questId == questId then return step end
    end
  end

  it("names elites near the step and mobs 3+ levels above the player", function()
    reset(13)
    expect(Route:View(stepFor("complete", 101)).careful).to_equal({ "Kolkar Bloodcharger (level 15 elite) nearby" })
    expect(Route:View(stepFor("complete", 103)).careful).to_equal({ "Razormane Mystic (level 16) nearby" })
    reset(14)
    expect(Route:View(stepFor("complete", 103)).careful).to_be_nil()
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
