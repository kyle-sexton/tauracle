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

-- D43 in the route service: the saved mark, its journal line, Realign with Undo, a skip taken back, and quests in the
-- log behind the mark. Step ids come from tests/fixtures/route/Route.lua's "1-6 Mulgore" guide, read by hand: #2 accepts
-- 747, #3 accepts 752, #7 turns in 752 and accepts 753, #9 completes 747, #10 turns in 747, #12 turns in 753 and accepts 755.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game
local function reset(level)
  game = { done = {}, log = {}, objectives = {}, level = level or 1 }
  TauracleCharacter = { mode = "fast" }
  TauracleJournal = nil
  ns.Journal:Init()
  ns.Facade.Route.lastId = false
end
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return game.level end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function(q) return game.done[q] == true end
api.IsQuestInLog = function(q) return game.log[q] == true end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function(q, i) return game.objectives[q .. ":" .. i] == true end
api.MapPosFromWorld = function() return nil end
api.HearthReady = function() return false end
api.MapName = function() return nil end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.QuestGreenRange = function() return 5 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end
reset()

local LEVELS = { [747] = 1, [752] = 1, [753] = 3, [755] = 4, [3094] = 2, [750] = 3 }
local OBJECTIVES = { [755] = { { kind = "item", name = "Claw" } } }
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Register({
  id = "Levels",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, id)
        return LEVELS[id] and { id = id, name = "Quest " .. id, level = LEVELS[id], objectives = OBJECTIVES[id] } or nil
      end,
    },
  },
})
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route

local function standAt(id, extra)
  TauracleCharacter.route = { mark = { standard = { id = id } } }
  for k, v in pairs(extra or {}) do
    TauracleCharacter.route[k] = v
  end
end

local function marks()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "route-mark" then out[#out + 1] = { e.data.from, e.data.to, e.data.why } end
  end
  return out
end

describe("Route mark", function()
  it("is saved where the route stands, journalled once per move with from, to and why", function()
    reset()
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#2")
    Route:Refresh()
    game.log[747] = true
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#3")
    expect(marks()).to_equal({ { nil, "1-6 Mulgore#2", "migrated" }, { "1-6 Mulgore#2", "1-6 Mulgore#3", "passed" } })
  end)

  it("never walks back to an open step it has passed (the quest abandoned)", function()
    reset()
    Route:Refresh()
    game.log[747] = true
    Route:Refresh()
    game.log[747] = nil
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#3")
    TauracleCharacter.route = nil
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
  end)

  it("brings a skipped step back when the skip is taken back", function()
    reset()
    Route:Refresh()
    ns.RouteChoices:Skip(Route:Current().value)
    Route:Refresh()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#3")
    ns.RouteChoices:Unskip()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
  end)

  it("keeps a quest in the log on the route from its steps behind the mark, and only while it is in the log", function()
    reset()
    standAt("1-6 Mulgore#12")
    game.log[747] = true
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#12")
    local behind = {}
    for i, item in ipairs(Route:Behind()) do
      behind[i] = item.step.id
    end
    expect(behind).to_equal({ "1-6 Mulgore#9", "1-6 Mulgore#10" })
    expect(Route:Uses()[747]).to_equal(true)
    local _, _, at = Route:Uses()
    expect(at[747]).to_equal(9)
    game.log[747], game.done[747] = nil, true
    expect(Route:Behind()).to_equal({})
    expect(Route:Uses()[747]).to_be_nil()
  end)
end)

describe("Route realign", function()
  it("previews a forward move, applies it, and undoes it back to the saved mark", function()
    reset()
    game.log[753] = true
    standAt("1-6 Mulgore#2")
    local plan = Route:Realignment()
    expect(plan.id).to_equal("1-6 Mulgore#8")
    expect(plan.line).to_equal(
      "Realign: move from 1-6 Mulgore #2 to 1-6 Mulgore #8 — Loot the Water Pitcher (a quest in your log)"
    )
    Route:Realign("button")
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#8")
    expect(Route:Realignment()).to_be_nil()
    local sections = ns.RouteChoices:Sections(
      nil,
      function() return {} end,
      function() return nil end,
      { undo = function() Route:Unrealign() end }
    )
    expect(sections[1].actions[1].label).to_equal("Undo realign")
    sections[1].actions[1].run()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    expect(marks()).to_equal({
      { "1-6 Mulgore#2", "1-6 Mulgore#8", "realign" },
      { "1-6 Mulgore#8", "1-6 Mulgore#2", "undo" },
    })
    local triggers = {}
    for _, e in ipairs(TauracleJournal.entries) do
      if e.kind == "route-mark" and e.data.why == "realign" then triggers[#triggers + 1] = e.data.trigger end
    end
    expect(triggers).to_equal({ "button" })
  end)

  it("keeps a quest it passes that waits on an earlier one, as walking past it does", function()
    reset()
    game.log[753] = true
    standAt("1-6 Mulgore#2")
    local passed = ns.RoutePort.Passed
    ns.RoutePort.Passed = function() return { [1151] = "waits", [1152] = "held", [1153] = "open" } end
    Route:Realign("button")
    ns.RoutePort.Passed = passed
    local red = TauracleCharacter.route.red
    expect({ red[1151], red[1152], red[1153] }).to_equal({ "waits", "held", nil })
  end)

  it("never moves the mark back to a step before it (D43): from #12, #7's quest work is behind", function()
    reset(7)
    standAt("1-6 Mulgore#12")
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#12")
    expect(Route:Realignment()).to_be_nil()
  end)

  it("passes a done quest and lands on the step of a full-experience quest in the log: no pickup travel", function()
    reset(7)
    game.done[752], game.log[753] = true, true
    expect(Route:Realignment().id).to_equal("1-6 Mulgore#8")
  end)
end)

describe("Route mark on a fresh login", function()
  local later
  local function login()
    reset()
    later = {}
    api.After = function(seconds, fn)
      if seconds >= 1 then later[#later + 1] = fn end
    end
    game.listed, game.complete = {}, {}
    standAt("1-6 Mulgore#9", { aside = { 753 } })
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
  end
  local function loggedIds()
    local out = {}
    for q in pairs(game.log) do
      out[#out + 1] = q
    end
    table.sort(out)
    return out
  end
  local function withLog(fn)
    local after, ids, count, complete, point, rows =
      api.After,
      api.QuestLogIds,
      api.QuestObjectiveCount,
      api.IsQuestComplete,
      api.PlayerWorldPosition,
      api.QuestObjectives
    api.QuestLogIds = loggedIds
    api.QuestObjectiveCount = function(q) return game.log[q] and (game.listed[q] or 0) or nil end
    api.QuestObjectives = function(q)
      local out = {}
      for i = 1, game.listed[q] or 0 do
        out[i] = { finished = false, fulfilled = 0, required = 1 }
      end
      return out
    end
    api.IsQuestComplete = function(q) return game.complete[q] == true end
    api.PlayerWorldPosition = function() return 500, 500, 1 end
    local ok, err = pcall(fn)
    for _, done in ipairs(later or {}) do
      done()
    end
    api.After, api.QuestLogIds, api.QuestObjectiveCount, api.IsQuestComplete, api.PlayerWorldPosition, api.QuestObjectives =
      after, ids, count, complete, point, rows
    if not ok then error(err, 0) end
  end

  it("stays, with the side stops, until the quest log has been read", function()
    withLog(function()
      login()
      Route:Refresh()
      expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#9")
      expect(TauracleCharacter.route.aside).to_equal({ 753 })
      game.log, game.listed = { [747] = true, [753] = true }, { [747] = 1, [753] = 1 }
      Route:Refresh()
      expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#9")
    end)
  end)

  it("is saved again for a log that is really empty once the wait is over", function()
    withLog(function()
      login()
      Route:Refresh()
      expect(#later).to_equal(1)
      later[1]()
      Route:Refresh()
      expect(Route:Mark("standard").id == "1-6 Mulgore#9").to_equal(false)
    end)
  end)

  it("is saved at once after a /reload", function()
    withLog(function()
      login()
      later[1]()
      standAt("1-6 Mulgore#9")
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
      Route:Refresh()
      expect(Route:Mark("standard").id == "1-6 Mulgore#9").to_equal(false)
    end)
  end)

  it("does not call a quest ready while its objectives are not listed yet", function()
    withLog(function()
      login()
      game.log[755] = true
      local ctx = Route:Context()
      local turnin = { kind = "turnin", questId = 755 }
      expect(ns.RoutePort.Element(turnin, ctx, ctx.state)).to_equal("unfinished")
      Route:Refresh()
      expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#9")
      game.complete[755] = true
      expect(ns.RoutePort.Element(turnin, ctx, ctx.state)).to_equal("open")
    end)
  end)

  it("calls a quest with no objectives in the data ready at once", function()
    withLog(function()
      login()
      game.log[3094] = true
      local ctx = Route:Context()
      expect(ns.RoutePort.Element({ kind = "turnin", questId = 3094 }, ctx, ctx.state)).to_equal("open")
    end)
  end)
end)
