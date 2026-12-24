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

-- D51 through the route service on tests/fixtures/route/Route.lua's "1-6 Mulgore" guide (read by hand: #2 accepts 747,
-- #3 accepts 752, #4 and #5 are for warriors, #6 completes with the next, #7 turns in 752 and accepts 753), with 752 put
-- at level 5: at level 1 it is 4 above the player (red), at level 2 it is 3 above (kept); the giver of 747 (level 1) asks for level 2. The player stands nowhere the
-- map can place (no world position), so no stop is a short detour and a red accept back comes on the Later: line.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game
local function reset(level)
  game = { done = {}, log = {}, level = level or 1 }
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
api.QuestObjectiveDone = function() return false end
api.QuestObjectives = function() return {} end
api.MapPosFromWorld = function() return nil end
api.HearthReady = function() return false end
api.MapName = function() return nil end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.QuestGreenRange = function() return 5 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end
reset()

local LEVELS = { [747] = 1, [752] = 5, [753] = 3, [755] = 3, [858] = 18, [863] = 16 }
local REQUIRED = { [747] = 2 }
local PRE = {}
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Register({
  id = "Levels",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, id)
        return LEVELS[id] and { id = id, name = "Quest " .. id, level = LEVELS[id], requiredLevel = REQUIRED[id] }
          or nil
      end,
      Prerequisites = function(_, id)
        return PRE[id] and { name = "Quest " .. id, single = PRE[id], group = {}, exclusive = {} } or nil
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

local function later()
  Route:Refresh()
  local line = Route:Current().later
  return line and line.text or "none"
end

local function journal(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = { subject = e.subject, data = e.data } end
  end
  return out
end

describe("Route service: red accepts (D51)", function()
  it("passes the red accept, moves the mark on, remembers it and journals route-skip reason red", function()
    reset(1)
    game.done[747] = true
    standAt("1-6 Mulgore#2")
    Route:Refresh()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#7")
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#7")
    expect(TauracleCharacter.route.red).to_equal({ [752] = true })
    local skip = journal("route-skip")
    expect(#skip).to_equal(1)
    expect(skip[1].data).to_equal({ red = 1, first = "1-6 Mulgore#3=red" })
  end)

  it("passes an accept below the quest's required level too, and remembers it", function()
    reset(1)
    standAt("1-6 Mulgore#2")
    Route:Refresh()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#7")
    expect(TauracleCharacter.route.red).to_equal({ [747] = true, [752] = true })
  end)

  it("never moves the mark back at the quest's level - 3: it comes back on the Later: line", function()
    reset(1)
    game.done[747] = true
    standAt("1-6 Mulgore#2")
    Route:Refresh()
    expect(Route:Current().later).to_be_nil()
    game.level = 2
    local current = Route:Current()
    expect(current.value.id).to_equal("1-6 Mulgore#7")
    expect(current.later.text).to_equal("Later: pick up Quest 752")
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#7")
  end)

  it("lets a remembered red accept go once the quest is taken", function()
    reset(2)
    standAt("1-6 Mulgore#7", { red = { [752] = true } })
    game.log[752] = true
    Route:Current()
    expect(TauracleCharacter.route.red).to_equal({})
  end)

  it(
    "brings the follow-ups of a passed red quest back one after the other as he does each, though they were never red",
    function()
      reset(1)
      for _, q in ipairs({ 747, 750, 3094 }) do
        game.done[q] = true
      end
      standAt("1-6 Mulgore#2")
      PRE[753], PRE[755] = { 752 }, { 753 }
      ns.Sources = setmetatable({}, { __index = registry })
      local passed = later()
      local mark = Route:Mark("standard").id
      game.level = 2
      local first = later()
      game.log[752] = true
      local taken = later()
      game.log[752], game.done[752] = nil, true
      local second = later()
      game.done[753] = true
      local third = later()
      game.done[755] = true
      local ended = later()
      PRE[753], PRE[755], ns.Sources = nil, nil, registry
      expect(table.concat({ passed, first, taken, second, third, ended }, "; ")).to_equal(
        "none; Later: pick up Quest 752; none; " .. "Later: pick up Quest 753; Later: pick up Quest 755; none"
      )
      expect(mark).to_equal("1-6 Mulgore#15")
      expect(Route:Mark("standard").id).to_equal(mark)
    end
  )

  it(
    "brings back a follow-up the guide names only once the quest before it is done, as The Escape after Ignition",
    function()
      local function on(kind) return { { kind = kind, questId = 858 } } end
      local function accept(q) return { kind = "accept", questId = q } end
      local turnin = { kind = "turnin", questId = 858 }
      local steps = {
        { elements = { accept(747) } },
        { elements = { accept(858) } },
        { elements = { turnin, accept(863) }, guards = on("isQuestComplete") },
        { elements = { accept(863) }, guards = on("isQuestTurnedIn") },
        { elements = { accept(750) } },
      }
      for i, s in ipairs(steps) do
        s.id, s.guide, s.index, s.variant, s.guards, s.warnings = "g#" .. i, "g", i, "standard", s.guards or {}, {}
      end
      local guarded = ns.SourceRegistry.New()
      guarded:Register({
        id = "RestedXP",
        trust = "verified",
        probe = function() return true end,
        provides = {
          RouteSource = { StepsFor = function() return steps end },
        },
      })
      guarded:Register({
        id = "Levels",
        trust = "verified",
        probe = function() return true end,
        provides = {
          QuestSource = {
            Quest = function(_, id) return { id = id, name = "Quest " .. id, level = LEVELS[id] } end,
            Prerequisites = function(_, id)
              return { name = "Quest " .. id, single = id == 863 and { 858 } or {}, group = {}, exclusive = {} }
            end,
          },
        },
      })
      guarded:Load()
      ns.Sources = guarded
      reset(14)
      game.done[747] = true
      standAt("g#1")
      local passed, kept = later(), {}
      for q, why in pairs(TauracleCharacter.route.red) do
        kept[q] = why
      end
      game.level = 16
      local first = later()
      game.log[858] = true
      local taken = later()
      game.log[858], game.done[858] = nil, true
      local second = later()
      game.done[863] = true
      local ended = later()
      ns.Sources = registry
      expect(kept).to_equal({ [858] = true, [863] = "waits" })
      expect({ passed, first, taken, second, ended }).to_equal({
        "none",
        "Later: pick up Quest 858",
        "none",
        "Later: pick up Quest 863",
        "none",
      })
      expect(Route:Mark("standard").id).to_equal("g#5")
    end
  )

  it("never passes the accept of a red quest already in the log: its turn-in stays", function()
    reset(1)
    game.done[747], game.log[752] = true, true
    standAt("1-6 Mulgore#2")
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#7")
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#7")
    expect(journal("route-skip")).to_equal({})
  end)
end)
