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
-- loads: addon/Tauracle/Features/Quests/Rules.lua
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
api.Now = function() return 1 end
TauracleCharacter, TauracleJournal = { mode = "fast" }, nil
ns.Journal:Init()

local done, log, level, quests, opens = {}, {}, 29, {}, {}
api.PlayerLevel = function() return level end
api.PlayerRaceId = function() return 6 end
api.PlayerClassId = function() return 11 end
api.PlayerFaction = function() return "Horde" end
api.HasBit = function(mask, b) return math.floor(mask / b) % 2 == 1 end
api.IsQuestCompleted = function(q) return done[q] == true end
api.IsQuestInLog = function(q) return log[q] == true end
api.QuestGreenRange = function() return 7 end
api.QuestDifficulty = function(q) return quests[q] and quests[q].level < level - 7 and "trivial" or "fair" end

api.PlayerMapPosition = function() return 1440, 0.5, 0.5 end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end

local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Quests",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, q) return quests[q] end,
      Followers = function(_, q) return opens[q] end,
    },
  },
})
registry:Load()
ns.Sources = registry

local st = ns.Facade.Route:Context().state
local HUNT, CLAW = 901, 902

local function hunt(opener, follower)
  HUNT, CLAW = HUNT + 2, CLAW + 2
  done, log, level = {}, {}, 29
  quests = {
    [HUNT] = {
      id = HUNT,
      name = "Hunt",
      level = 20,
      requiredLevel = 20,
      objectives = {},
      starters = { 7 },
      finishers = { 7 },
    },
    [CLAW] = { id = CLAW, name = "Claw", level = 30, requiredLevel = 20, objectives = {} },
  }
  for k, v in pairs(opener or {}) do
    quests[HUNT][k] = v
  end
  for k, v in pairs(follower or {}) do
    quests[CLAW][k] = v
  end
  opens = { [HUNT] = { CLAW } }
end

describe("Route service: a gray talk-only quest that opens paying work", function()
  it("is not gray while a quest it opens still pays", function()
    hunt()
    expect(st:Gray(HUNT)).to_equal(false)
    expect(st:GrayAt(HUNT, 37)).to_equal(false)
    expect(st:GrayAt(HUNT, 38)).to_equal(true)
  end)

  it("is gray when it opens nothing", function()
    hunt()
    opens = {}
    expect(st:Gray(HUNT)).to_equal(true)
  end)

  it("is gray once the quest it opens is turned in or in the log", function()
    hunt()
    done[CLAW] = true
    expect(st:Gray(HUNT)).to_equal(true)
    hunt()
    log[CLAW] = true
    expect(st:Gray(HUNT)).to_equal(true)
  end)

  it("is gray when the quest it opens is gray, too high to take or for another class", function()
    for _, follower in ipairs({ { level = 21 }, { level = 0 }, { requiredLevel = 30 }, { classes = 1 }, { races = 1 } }) do
      hunt(nil, follower)
      expect(st:Gray(HUNT)).to_equal(true)
    end
    hunt(nil, { classes = 1024, races = 32 })
    expect(st:Gray(HUNT)).to_equal(false)
  end)

  it("is gray when another giver takes it, a trip of its own", function()
    hunt({ finishers = { 8 } })
    expect(st:Gray(HUNT)).to_equal(true)
  end)

  it("is gray when it asks for more than talk", function()
    for _, opener in ipairs({ { objectives = { { kind = "creature" } } }, { startItem = { id = 1 } }, { special = 2 } }) do
      hunt(opener)
      expect(st:Gray(HUNT)).to_equal(true)
    end
  end)

  it("reads the Skyborne race by its own bit", function()
    api.PlayerRaceId = function() return 96 end
    hunt(nil, { races = 2 ^ 33 })
    expect(st:Gray(HUNT)).to_equal(false)
    hunt(nil, { races = 2 ^ 32 })
    expect(st:Gray(HUNT)).to_equal(true)
    api.PlayerRaceId = function() return 6 end
  end)
end)
