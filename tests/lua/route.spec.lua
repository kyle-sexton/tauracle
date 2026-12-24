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
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game = {}
local function reset(level)
  game = { done = {}, log = {}, objectives = {}, level = level or 1, xp = 0, accepted = {} }
  if TauracleCharacter then TauracleCharacter.route = nil end
end
reset()
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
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
api.HearthReady = function() return false end
api.MapName = function(uiMapId) return uiMapId == 1412 and "Mulgore" or nil end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end

TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route
local tauren =
  { class = "DRUID", race = "Tauren", faction = "Horde", level = 1, game = "FOREVER", variant = "standard" }

local function act(step)
  local ctx = Route:Context()
  for _, e in ipairs(step.elements) do
    if ns.RouteFilter.Applies(e.filter, ctx) then
      if e.kind == "accept" then
        game.log[e.questId] = true
        game.accepted[e.questId] = true
      elseif e.kind == "complete" then
        game.objectives[e.questId .. ":" .. (e.objective or 1)] = true
      elseif e.kind == "turnin" then
        game.log[e.questId] = nil
        game.done[e.questId] = true
      elseif e.kind == "xp" then
        if e.xp and e.xp < 0 then
          game.level, game.xp = e.level - 1, 1000 + e.xp
        else
          game.level, game.xp = e.level, e.xp or 0
        end
      end
    end
  end
end

local function routeSteps()
  local out = {}
  for _, entry in ipairs(TauracleJournal.entries) do
    if entry.kind == "route-step" then out[#out + 1] = entry end
  end
  return out
end

describe("Route chain", function()
  it(
    "starts a Tauren at the lowest guide made for Tauren and follows next, skipping a name that is not compiled",
    function()
      local steps = ns.RoutePort.Chain(ns.GeneratedRoute.guides, tauren)
      expect(steps[1].guide).to_equal("1-6 Mulgore")
      expect(steps[1].id).to_equal("1-6 Mulgore#1")
      expect(steps[#steps].guide).to_equal("6-12 Mulgore")
      local guides = {}
      for _, step in ipairs(steps) do
        guides[step.guide] = true
      end
      expect(guides).to_equal({ ["1-6 Mulgore"] = true, ["6-12 Mulgore"] = true })
    end
  )

  it("starts an Orc in Durotar and a Tauren in the survival guide when safe", function()
    local orc =
      { class = "WARRIOR", race = "Orc", faction = "Horde", level = 1, game = "FOREVER", variant = "standard" }
    expect(ns.RoutePort.Chain(ns.GeneratedRoute.guides, orc)[1].guide).to_equal("1-6 Durotar")
    local safe =
      { class = "DRUID", race = "Tauren", faction = "Horde", level = 1, game = "FOREVER", variant = "survival" }
    expect(ns.RoutePort.Chain(ns.GeneratedRoute.guides, safe)[1].guide).to_equal("1-6 Tauren")
  end)
end)

describe("Route xp checkpoints", function()
  local function at(level, into)
    return { Level = function() return level end, Xp = function() return into, 1000 end }
  end
  local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 1, game = "FOREVER" }
  local function status(e, level, into) return ns.RoutePort.Element(e, ctx, at(level, into)) end

  it("are reached at the level, an amount of xp into it or short of it, or a fraction of the way into it", function()
    local cases = {
      { { kind = "xp", level = 5 }, { { 4, 999, "open" }, { 5, 0, "done" } } },
      { { kind = "xp", level = 5, xp = 300 }, { { 5, 299, "open" }, { 5, 300, "done" }, { 6, 0, "done" } } },
      { { kind = "xp", level = 5, xp = -200 }, { { 4, 799, "open" }, { 4, 800, "done" }, { 5, 0, "done" } } },
      {
        { kind = "xp", level = 18, xp = 0.75 },
        { { 18, 749, "open" }, { 18, 750, "done" }, { 19, 0, "done" }, { 17, 999, "open" } },
      },
    }
    local got, want = {}, {}
    for i, case in ipairs(cases) do
      for j, row in ipairs(case[2]) do
        got[i .. ":" .. j], want[i .. ":" .. j] = status(case[1], row[1], row[2]), row[3]
      end
    end
    expect(got).to_equal(want)
  end)
end)

describe("Route service", function()
  it("shows the first step a Tauren Druid has to do: Grull Hawkwind's quest", function()
    reset()
    local current = Route:Current()
    expect(current.value.id).to_equal("1-6 Mulgore#2")
    expect(current.provenance.sourceId).to_equal("RestedXP")
  end)

  it(
    "walks 30 steps of the Mulgore route without stalling, in order, and never takes an Orc or Warrior quest",
    function()
      reset()
      local order = {}
      for i, step in ipairs(ns.RoutePort.Chain(ns.GeneratedRoute.guides, tauren)) do
        order[step.id] = i
      end
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      local last, reachedSecondGuide = 0, false
      for _ = 1, 30 do
        local current = Route:Current()
        expect(current ~= nil).to_equal(true)
        local at = order[current.value.id]
        expect(at > last).to_equal(true)
        last = at
        reachedSecondGuide = reachedSecondGuide or current.value.guide == "6-12 Mulgore"
        act(current.value)
        ns.Events:Dispatch("QUEST_LOG_UPDATE")
      end
      expect(reachedSecondGuide).to_equal(true)
      expect(game.accepted[9999]).to_be_nil()
      expect(game.accepted[3091]).to_be_nil()
      expect(game.accepted[3094]).to_equal(true)
      expect(#routeSteps() >= 30).to_equal(true)
    end
  )

  it(
    "gives the Now tab the current step's view first, then the steps after it, and nothing with the route off",
    function()
      reset()
      local ahead = Route:Ahead(2)
      expect(#ahead).to_equal(3)
      expect(ahead[1]).to_equal(Route:View(Route:Current().value))
      TauracleCharacter.mode = "complete"
      expect(Route:Ahead(2)).to_equal({})
      TauracleCharacter.mode = "fast"
    end
  )

  it("lists the next steps without a step the player skipped, each with the note kept on it", function()
    reset()
    local texts = function(views)
      local out = {}
      for i, v in ipairs(views) do
        out[i] = v.text
      end
      return out
    end
    expect(texts(Route:Ahead(2))).to_equal({
      "Talk to Grull Hawkwind - Accept 747",
      "Talk to Chief Hawkwind - Accept 752",
      "Talk to Greatmother Hawkwind - Accept 753",
    })
    TauracleCharacter.route = { skipped = { ["752:a"] = true } }
    ns.Settings:Remember("routeNotes", { ["752:t"] = "Pitcher is by the tent" })
    local ahead = Route:Ahead(2)
    expect(texts(ahead)).to_equal({
      "Talk to Grull Hawkwind - Accept 747",
      "Talk to Greatmother Hawkwind - Accept 753",
      "Talk to Grull Hawkwind - Accept 3094, Accept 750",
    })
    expect({ ahead[1].note, ahead[2].note }).to_equal({ nil, "Pitcher is by the tent" })
    TauracleCharacter.route = nil
  end)

  it("journals each step change once, with its guide, place in the guide and quests", function()
    reset()
    TauracleJournal = nil
    ns.Journal:Init()
    Route.lastId = nil
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    ns.Events:Dispatch("ZONE_CHANGED_NEW_AREA")
    local entries = routeSteps()
    expect(#entries).to_equal(1)
    expect(entries[1].subject).to_equal("1-6 Mulgore#2")
    expect(entries[1].data.guide).to_equal("1-6 Mulgore")
    expect(entries[1].data.index).to_equal(2)
    expect(entries[1].data.quests).to_equal({ 747 })
    expect(entries[1].data.variant).to_equal("standard")
  end)

  it("highlights the quest pin of an accept step, by quest id", function()
    reset()
    Route.lastId = nil
    Route:Refresh()
    expect(ns.MapPins.highlighted).to_equal("quest:747:")
  end)

  it("highlights the turn-in pin once a step's quests are ready to turn in", function()
    reset(2)
    game.done = { [747] = true, [752] = true }
    game.log = { [753] = true, [3094] = true, [750] = true }
    game.objectives = { ["753:1"] = true }
    game.counts = { [753] = 1 }
    Route.lastId = nil
    Route:Refresh()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#12")
    expect(ns.MapPins.highlighted).to_equal("turnin:753:")
  end)

  it("never goes back to a quest the player skipped once a later step is done", function()
    reset()
    game.done = { [747] = true }
    game.log = { [750] = true }
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#10")
  end)

  it(
    "drops a level-gated step once the level is reached, and keeps a guide the player has outleveled by its range (D43)",
    function()
      reset(7)
      local current = Route:Current()
      expect(current.value.id).to_equal("1-6 Mulgore#2")
      local grind
      for _, step in ipairs(current.steps) do
        if step.text == "Grind to level 4" then grind = step end
      end
      expect(ns.RoutePort.Applies(grind, Route:Context(), { Level = function() return 7 end })).to_equal(false)
      expect(
        ns.RoutePort.Applies(
          grind,
          Route:Context(),
          { Level = function() return 3 end, Xp = function() return 0, 1000 end }
        )
      ).to_equal(true)
    end
  )

  it("follows the survival route when safe is on, and is off in complete mode", function()
    reset()
    TauracleCharacter = { mode = "fast", safe = true }
    expect(Route:Current().value.guide).to_equal("1-6 Tauren")
    TauracleCharacter = { mode = "complete" }
    expect(Route:Current()).to_be_nil()
    TauracleCharacter = { mode = "fast" }
  end)

  it("puts the step's warnings in the line in every mode", function()
    reset()
    local step = ns.RoutePort.Chain(ns.GeneratedRoute.guides, tauren)[9]
    expect(Route:View(step).careful).to_equal({ "Plainstriders hit hard at level 1" })
    expect(Route:View(step).where).to_equal("Mulgore 47.4, 83.1")
  end)

  it("shows a warning with a filter only to the characters it is for", function()
    reset()
    local step = ns.RoutePort.Chain(ns.GeneratedRoute.guides, tauren)[9]
    local kept = step.warnings
    step.warnings =
      { "For all", { text = "For druids", filter = "Druid" }, { text = "For priests", filter = "Priest" } }
    local careful = Route:View(step).careful
    step.warnings = kept
    expect(careful).to_equal({ "For all", "For druids" })
  end)

  it("hides the line when no step is left", function()
    reset(60)
    local calls, last = 0, "unset"
    ns.RouteLine.Show = function(_, view)
      calls, last = calls + 1, view
    end
    Route.lastId = "x"
    Route:Refresh()
    expect(calls).to_equal(1)
    expect(last).to_be_nil()
  end)
end)

local function overlaySources(real, answer)
  return {
    Answers = function(_, ...) return real:Answers(...) end,
    Ask = function(_, port, method, q, ...)
      local value = port == "QuestSource" and answer(method, q)
      if value then return { value = value } end
      return real:Ask(port, method, q, ...)
    end,
  }
end

local function withWorld(answer, detour, fn)
  local real, toWorld, at, guide = ns.Sources, api.MapToWorld, api.PlayerWorldPosition, ns.RouteGuide
  ns.Sources = overlaySources(real, answer)
  api.MapToWorld = function(_, x, y) return x * 1000, y * 1000, 1 end
  api.PlayerWorldPosition = function() return 0, 0, 1 end
  if detour then ns.RouteGuide = { Detour = detour } end
  local ok, err = pcall(fn)
  ns.Sources, api.MapToWorld, api.PlayerWorldPosition, ns.RouteGuide = real, toWorld, at, guide
  if not ok then error(err, 0) end
end

describe("Route steps the player cannot do yet", function()
  local before = {
    [752] = { name = "Betrayal from Within", single = { 9002 }, group = {}, exclusive = {} },
    [9002] = { name = "Blood Shards of Agamaggan", single = { 9001 }, group = {}, exclusive = {} },
    [9001] = { name = "Tribes at War", single = {}, group = {}, exclusive = {} },
  }
  local function withPrerequisites(fn)
    local real = ns.Sources
    ns.Sources = overlaySources(real, function(method, q) return method == "Prerequisites" and before[q] end)
    local ok, err = pcall(fn)
    ns.Sources = real
    if not ok then error(err, 0) end
  end

  it("moves past an accept whose prerequisite is not done, and says on the step line what opens it", function()
    withPrerequisites(function()
      reset()
      game.log[747], game.log[9001] = true, true
      local current = Route:Current()
      expect(current.value.text).to_equal("Talk to Greatmother Hawkwind")
      expect(Route:View(current.value, nil, nil, current.waiting).text).to_equal(
        "Talk to Greatmother Hawkwind - Accept 753 - Betrayal from Within needs Blood Shards of Agamaggan first, which opens after you turn in Tribes at War"
      )
      expect(Route:Ahead(1)[1].text).to_equal(Route:View(current.value, nil, nil, current.waiting).text)
      game.log[9002] = true
      expect(Route:View(current.value, nil, nil, Route:Current().waiting).text).to_equal(
        "Talk to Greatmother Hawkwind - Accept 753 - Betrayal from Within opens after you turn in Blood Shards of Agamaggan"
      )
      game.log[9001], game.log[9002] = nil, nil
      expect(Route:View(current.value, nil, nil, Route:Current().waiting).text).to_equal(
        "Talk to Greatmother Hawkwind - Accept 753 - Betrayal from Within needs Blood Shards of Agamaggan first"
      )
    end)
  end)

  it("offers a quest given only while another is in the log just then, as Nesingwary's chapters are", function()
    withPrerequisites(function()
      reset()
      local betrayal = before[752]
      before[752] = { name = "Chapter I", single = {}, group = {}, exclusive = {}, parent = 9003 }
      before[9003] = { name = "The Green Hills of Stranglethorn", single = {}, group = {}, exclusive = {} }
      game.log[747] = true
      local function seen()
        local current = Route:Current()
        return Route:View(current.value, nil, nil, current.waiting).text
      end
      local without = seen()
      game.log[9003] = true
      local with = Route:Current().value.text
      game.log[9003], game.done[9003] = nil, true
      local after = seen()
      before[752], before[9003] = betrayal, nil
      expect({ without, with, after }).to_equal({
        "Talk to Greatmother Hawkwind - Accept 753 - Chapter I needs The Green Hills of Stranglethorn first",
        "Talk to Chief Hawkwind",
        "Talk to Greatmother Hawkwind - Accept 753 - Chapter I is closed: you took The Green Hills of Stranglethorn",
      })
    end)
  end)

  it("comes back to the accept once its prerequisite is turned in this session", function()
    withPrerequisites(function()
      reset()
      game.log[747], game.done[9001] = true, true
      expect(Route:Current().value.text).to_equal("Talk to Greatmother Hawkwind")
      ns.Events:Dispatch("QUEST_TURNED_IN", 9002)
      expect(Route:Current().value.text).to_equal("Talk to Chief Hawkwind")
      expect(Route:Current().waiting).to_equal({})
    end)
  end)
end)

describe("RestedXP adapter", function()
  it("probes the compiled route and converts a point, falling back to the guide's map coordinates", function()
    local ok, detail = ns.SourceAdapters.RestedXP.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("guides=5 version=fixture point=1412:0.449,0.771 (guide)")
  end)

  it("reports the converted point beside the guide's own coordinates when the game converts it", function()
    api.MapPosFromWorld = function() return 0.45, 0.77 end
    local _, detail = ns.SourceAdapters.RestedXP.probe()
    api.MapPosFromWorld = function() return nil end
    expect(detail).to_equal("guides=5 version=fixture point=1412:0.450,0.770 guide=0.449,0.771 off=0.001")
  end)

  it("fails the probe when the route data did not load", function()
    local route = ns.GeneratedRoute
    ns.GeneratedRoute = nil
    local ok, detail = ns.SourceAdapters.RestedXP.probe()
    ns.GeneratedRoute = route
    expect(ok).to_equal(false)
    expect(detail).to_equal("route data not loaded (run node tools/route.mjs)")
  end)
end)

describe("Route orphans and quest experience", function()
  it("lists the quests in the log no step from the current one on names, and none when there is no route", function()
    reset()
    game.log = { [747] = true, [9001] = true }
    api.QuestLogIds = function()
      local ids = {}
      for id in pairs(game.log) do
        ids[#ids + 1] = id
      end
      table.sort(ids)
      return ids
    end
    expect(Route:Orphans()).to_equal({ 9001 })
    TauracleCharacter.mode = "complete"
    expect(Route:Orphans()).to_equal({})
    TauracleCharacter.mode = "fast"
  end)

  it(
    "adds the experience a quest gives at the player's level to its open quest text, replacing a base figure",
    function()
      reset()
      ns.Facade.Quests = { Xp = function(_, id, level) return id == 747 and level == 1 and 420 or 0 end }
      local step = {
        text = "Speak",
        elements = {
          { kind = "accept", questId = 747, text = "The Hunt Begins (875 xp)" },
          { kind = "accept", questId = 750, text = "Other" },
        },
        guards = {},
        warnings = {},
      }
      expect(Route:View(step).text).to_equal("Speak - The Hunt Begins (420 xp), Other")
      ns.Features:Set("questXp", false)
      expect(Route:View(step).text).to_equal("Speak - The Hunt Begins (875 xp), Other")
      ns.Features:Set("questXp", true)
      ns.Facade.Quests = nil
    end
  )
end)

describe("Route training stops and class quests", function()
  local function stub(quest)
    ns.Facade.Training = {
      Priorities = function()
        return {
          key = { { spellId = 1328618, level = 24 } },
          minor = {},
          keyNames = { "Ferocious Bite" },
          minorNames = {},
          waited = 0,
          affordable = false,
          minorAffordable = true,
          priceText = "1g",
          needText = "40s",
          keyCost = "1 skill, 1g",
          allCost = "1 skill, 1g",
          quests = { quest or { spellId = 768, name = "Cat Form", key = true, waited = 3, quests = { 98362 } } },
        }
      end,
    }
    ns.Events:Dispatch("SPELLS_CHANGED")
  end

  local function giver(method, q)
    if method == "Quest" and (q == 98362 or q == 31) then
      return { id = q, starts = { { uiMapId = 1450, x = 0.4, y = 0.5 } } }
    end
  end

  local function withGiver(yards, fn)
    local name, bind, ready, shown = api.MapName, api.BindLocation, api.HearthReady, Route.current
    local map, sub, zone = api.PlayerMapId, api.SubZoneText, api.MapZone
    api.PlayerMapId, api.SubZoneText, api.MapZone =
      function() return 1412 end, function() return "" end, function(id) return id end
    api.MapName = function(uiMapId) return uiMapId == 1450 and "Moonglade" or name(uiMapId) end
    local ok, err = pcall(withWorld, giver, yards and function(_, via) return via and yards or math.huge end, fn)
    api.MapName, api.BindLocation, api.HearthReady, Route.current, ns.Facade.Training = name, bind, ready, shown, nil
    api.PlayerMapId, api.SubZoneText, api.MapZone = map, sub, zone
    ns.Features:Set("trainingStops", true)
    if not ok then error(err, 0) end
  end
  local aquatic = { spellId = 1066, name = "Aquatic Form", key = true, waited = 10, quests = { 31 } }

  it("puts a far key class quest first only when the hearth reaches it, with training stops off too", function()
    reset()
    ns.Features:Set("trainingStops", false)
    withGiver(nil, function()
      stub(aquatic)
      api.HearthReady, api.BindLocation = function() return true end, function() return "The Crossroads" end
      expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
      api.HearthReady, api.BindLocation = function() return false end, function() return "Moonglade" end
      expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
      api.HearthReady = function() return true end
      local current = Route:Current()
      expect({ current.value.id, current.value.trip, current.value.travel }).to_equal({
        "tauracle:classquest:31",
        "hearth",
        "Use your hearthstone: it is bound in Moonglade",
      })
    end)
  end)

  it("keeps the class quest the route shows up to STAY times its limit (a key one's twice KEY_DETOUR)", function()
    reset()
    withGiver(2000, function()
      stub(aquatic)
      expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
      Route.current = { inserted = true, value = { id = "tauracle:classquest:31" } }
      expect(Route:Current().value.id).to_equal("tauracle:classquest:31")
    end)
  end)

  it(
    "puts the key class quest first, keeps the guide's step and place behind it, and says what a stop waits on",
    function()
      reset()
      withGiver(nil, function()
        stub()
        api.HearthReady, api.BindLocation = function() return true end, function() return "Moonglade" end
        local current = Route:Current()
        expect(current.inserted).to_equal(true)
        expect(current.value.reason).to_equal("Class quest: Cat Form (key for your plan)")
        expect(current.value.elements[1]).to_equal({ kind = "accept", questId = 98362, text = "quest 98362" })
        expect(current.guided.id).to_equal("1-6 Mulgore#2")
        expect(current.note).to_equal("Train Ferocious Bite once you have 1g (need 40s more)")
        local ahead = Route:Ahead(1)
        expect(#ahead).to_equal(2)
        expect(ahead[1].reason).to_equal("Class quest: Cat Form (key for your plan)")
        expect(ahead[1].text).to_equal(
          "Class quest: Cat Form (key for your plan) - quest 98362 - Train Ferocious Bite once you have 1g (need 40s more)"
        )
      end)
    end
  )

  it("inserts nothing with both switches off", function()
    reset()
    stub()
    ns.Settings:Set("classQuests", "off")
    ns.Features:Set("trainingStops", false)
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    expect(Route:Current().inserted).to_be_nil()
    ns.Settings:Set("classQuests", "way")
    ns.Features:Set("trainingStops", true)
    ns.Facade.Training = nil
  end)

  local cat = { spellId = 768, name = "Cat Form", key = true, waited = 3, quests = { 98362 } }
  local choices = {
    { "now", "tauracle:classquest:31", nil },
    { "way", "1-6 Mulgore#2", "Later: class quest quest 31 (Moonglade) (+1)" },
    { true, "1-6 Mulgore#2", "Later: class quest quest 31 (Moonglade) (+1)" },
    { "off", "1-6 Mulgore#2", nil },
    { false, "1-6 Mulgore#2", nil },
  }
  for _, c in ipairs(choices) do
    it(
      string.format("with class quests saved as %s, shows %s and %s", tostring(c[1]), c[2], c[3] or "no Later line"),
      function()
        reset()
        withGiver(nil, function()
          ns.Facade.Training = {
            Priorities = function()
              return {
                key = {},
                minor = {},
                keyNames = {},
                minorNames = {},
                waited = 0,
                affordable = true,
                minorAffordable = true,
                quests = { cat, aquatic },
              }
            end,
          }
          ns.Events:Dispatch("SPELLS_CHANGED")
          ns.Settings.adapter:Write("classQuests", c[1], "account")
          api.HearthReady, api.BindLocation = function() return false end, function() return "Moonglade" end
          local current = Route:Current()
          expect({ current.value.id, current.later and current.later.text }).to_equal({ c[2], c[3] })
          if c[3] then expect(current.later.point).to_equal({ uiMapId = 1450, x = 0.4, y = 0.5 }) end
          if c[1] == "now" then expect(current.value.trip).to_be_nil() end
        end)
        ns.Settings:Reset("classQuests")
      end
    )
  end
end)

describe("Route turn-ins on the way", function()
  local function finisher(method, q)
    if method == "Quest" and q == 865 then
      return { id = 865, name = "Raptor Horns", ends = { { uiMapId = 1412, x = 0.01, y = 0.01 } }, finishers = { 3065 } }
    end
    if method == "Npc" and q == 3065 then
      return { id = 3065, name = "Yaw Sharpmane", points = { { uiMapId = 1412, x = 0.01, y = 0.01 } } }
    end
  end

  local function withFinished(fn)
    ns.Facade.Quests = { Finished = function() return { 865 } end, Xp = function() return 0 end }
    local ok, err = pcall(withWorld, finisher, function() return 0 end, fn)
    ns.Facade.Quests = nil
    if not ok then error(err, 0) end
  end

  it("puts the turn-in ahead of the guide's step, keeping the guide's place behind it", function()
    withFinished(function()
      reset()
      local current = Route:Current()
      expect(current.inserted).to_equal(true)
      expect(current.value.reason).to_equal("Turn in Raptor Horns to Yaw Sharpmane in Mulgore (on the way)")
      expect(current.value.elements).to_equal({ { kind = "turnin", questId = 865 } })
      expect(current.guided.id).to_equal("1-6 Mulgore#2")
    end)
  end)

  it("leaves a turn-in the player skipped aside", function()
    withFinished(function()
      reset()
      ns.RouteChoices:Skip(Route:Current().value)
      expect(Route:Current().inserted).to_be_nil()
      ns.RouteChoices:Unskip()
    end)
  end)

  it("inserts nothing with the switch off", function()
    ns.Features:Set("routeTurnIns", false)
    withFinished(function()
      reset()
      expect(Route:Current().inserted).to_be_nil()
    end)
    ns.Features:Set("routeTurnIns", true)
  end)
end)
