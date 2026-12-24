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
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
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
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua
-- loads: tests/lua/support/RouteClient.lua

-- D47 in the route service: the giver of 1-6 Mulgore #2 (accept 747, Grull Hawkwind at Mulgore 44.92, 77.12) made an
-- escort quest by its flags, the player standing 30 yd from his place. The sighting timer, the Meanwhile stop (the walk's
-- next step, #3 Talk to Chief Hawkwind), the kept mark, the conversation check, the return when he is seen, the journal
-- lines and the friendly nameplates hint.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local now, plates, inSight, cvar, said
local BRAVE = 3217
local function showFriendlyPlate()
  api.UnitNpcId = function() return BRAVE end
  ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate1")
end
local function reset()
  now, plates, inSight, cvar, said = 1000, {}, nil, "0", {}
  TauracleCharacter = { mode = "fast" }
  TauracleJournal = nil
  ns.Journal:Init()
  ns.Facade.Route.lastId = false
  ns.Facade.Route.watch, ns.Facade.Route.sightings, ns.Facade.Route.friendlyPlates = nil, {}, nil
end
api.Now = function() return now end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerLevel = function() return 1 end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.QuestObjectiveDone = function() return false end
api.MapToWorld = function(_, x, y) return x * 1000, y * 1000, 1 end
api.PlayerWorldPosition = function() return 449.2, 801.2, 1 end
api.OnTaxi = function() return false end
api.HearthReady = function() return false end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.QuestGreenRange = function() return 5 end
api.PlayerMapId = function() return 1412 end
api.MapZone = function() return 1412 end
api.SubZoneText = function() return "" end
api.UnitInSight = function() return inSight end
api.NameplateNpcIds = function() return plates end
api.GetCVar = function() return cvar end
ns.Notices.Say = function(_, text) said[#said + 1] = text end
reset()

local GRULL = 2981
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Register({
  id = "Quests",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, id)
        if id == 747 then
          return { id = 747, name = "The Hunt Begins", level = 1, flags = 2, special = 2, starters = { GRULL } }
        end
        return { id = id, name = "Quest " .. id, level = 1 }
      end,
      Npc = function(_, id)
        if id == BRAVE then return { id = BRAVE, name = "Brave Wildrunner", friendly = "H", points = {} } end
        if id == 3035 then return { id = 3035, name = "Flatland Cougar", points = {} } end
        return id == GRULL
            and { id = GRULL, name = "Grull Hawkwind", points = { { uiMapId = 1412, x = 0.4492, y = 0.7712 } } }
          or nil
      end,
    },
  },
})
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route

local function absentLines()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "route-absent" then out[#out + 1] = { e.subject, e.data.verdict, e.data.why, e.data.seen } end
  end
  return out
end

local function withLoggedQuest(questFor, logIds, body)
  ns.Features:Set("routeTurnIns", true)
  ns.Facade.Quests = { Finished = function() return {} end, Xp = function() return 0 end }
  api.QuestLogIds = logIds
  api.QuestObjectives = function() return { { finished = false } } end
  local source = registry.byId.Quests.provides.QuestSource
  local quest = source.Quest
  source.Quest = function(self, id) return questFor(id) or quest(self, id) end
  local ok, err = pcall(body)
  source.Quest = quest
  ns.Facade.Quests, api.QuestLogIds = nil, nil
  if not ok then error(err, 0) end
end

describe("D47: an absent escort giver", function()
  it("shows his step until 15 s near him have passed without a sighting", function()
    reset()
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    now = now + 14
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
  end)

  it("then shows the walk's next step meanwhile, worded as the owner set it, and keeps the mark on his step", function()
    reset()
    showFriendlyPlate()
    Route:Refresh()
    now = now + 15
    Route:Refresh()
    local current = Route:Current()
    expect(current.value.label).to_equal("Meanwhile")
    expect(
      string.find(
        current.value.reason,
        "Grull Hawkwind is not here (escort under way or respawning). Meanwhile: Talk to Chief Hawkwind",
        1,
        true
      )
    ).to_equal(1)
    expect(current.guided.id).to_equal("1-6 Mulgore#2")
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#2")
    expect(absentLines()).to_equal({ { "Grull Hawkwind", "unseen", "escort", nil } })
  end)

  it("stays absent when the player walks off, and brings his step back once his nameplate shows", function()
    reset()
    showFriendlyPlate()
    Route:Current()
    now = now + 15
    Route:Current()
    api.PlayerWorldPosition = function() return 449.2, 2000, 1 end
    now = now + 60
    expect(Route:Current().value.label).to_equal("Meanwhile")
    plates = { GRULL }
    now = now + 1
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    expect(absentLines()[2]).to_equal({ "Grull Hawkwind", "back", nil, "nameplate" })
    api.PlayerWorldPosition = function() return 449.2, 801.2, 1 end
  end)

  it("is never absent while his name is in sight", function()
    reset()
    showFriendlyPlate()
    inSight = "nameplate"
    Route:Current()
    now = now + 30
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
  end)

  it("counts a conversation without his quest as taken at once", function()
    reset()
    Route:Current()
    api.TalkingNpcId = function() return GRULL end
    api.GossipQuests = function() return {}, {} end
    api.GreetingQuests = function() return {}, {} end
    api.QuestId = function() return 0 end
    ns.Events:Dispatch("GOSSIP_SHOW")
    expect(Route:Current().value.label).to_equal("Meanwhile")
    expect(absentLines()[1][2]).to_equal("taken")
    expect(
      string.find(
        Route:Current().value.reason,
        "Grull Hawkwind does not offer the quest now (escort under way or respawning)",
        1,
        true
      )
    ).to_equal(1)
  end)

  it("never calls him away while no friendly NPC has shown a nameplate", function()
    reset()
    Route:Current()
    now = now + 60
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    api.UnitNpcId = function() return 3035 end
    ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate1")
    plates = { 3035 }
    now = now + 60
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    expect(absentLines()).to_equal({})
    plates = { BRAVE }
    expect(Route:Current().value.label).to_equal("Meanwhile")
  end)

  it("offers an open objective of a quest the route never names when it lies on the way, and journals why", function()
    reset()
    local function glowingShard(id)
      if id ~= 9001 then return nil end
      return {
        id = 9001,
        name = "The Glowing Shard",
        level = 23,
        objectives = { { name = "Sputtervalve", points = { { uiMapId = 1412, x = 0.4492, y = 0.8012 } } } },
      }
    end
    withLoggedQuest(glowingShard, function() return { 9001 } end, function()
      local current = Route:Current()
      expect(current.value.id).to_equal("tauracle:work:9001")
      expect(current.value.reason).to_equal("Finish The Glowing Shard: Sputtervalve (not on the route; on your way)")
      local offers = {}
      for _, e in ipairs(TauracleJournal.entries) do
        if e.kind == "route-offer" then offers[#offers + 1] = e.data.why end
      end
      expect(offers).to_equal({ "off-route" })
    end)
  end)

  it(
    "names a target on a border by the player's own map, and a place that is only on the next map by that map",
    function()
      reset()
      local wanted, points = 9001, nil
      local function wantedQuest(id)
        if id ~= wanted then return nil end
        return { id = id, name = "Wanted", level = 23, objectives = { { name = "Arnak", points = points } } }
      end
      withLoggedQuest(wantedQuest, function() return { wanted } end, function()
        local function shownMap(places)
          wanted, points = wanted + 1, places
          local step = Route:Current().value
          expect(step.id).to_equal("tauracle:work:" .. wanted)
          return step.point.uiMapId
        end
        local beyond = { uiMapId = 1413, x = 0.4492, y = 0.8012 }
        expect(shownMap({ beyond, { uiMapId = 1412, x = 0.4532, y = 0.8052 } })).to_equal(1412)
        expect(shownMap({ beyond, { uiMapId = 1412, x = 0.4892, y = 0.8012 } })).to_equal(1413)
        expect(shownMap({ beyond })).to_equal(1413)
      end)
    end
  )

  it("says once what friendly nameplates are for, and nothing while they are on", function()
    reset()
    Route:Current()
    Route.lastId = false
    Route:Current()
    expect(#said).to_equal(1)
    expect(string.find(said[1], "nameplates for friendly NPCs", 1, true) ~= nil).to_equal(true)
    reset()
    cvar = "1"
    Route:Current()
    expect(#said).to_equal(0)
    reset()
    api.GetCVar = function(name) return name == "nameplateShowFriendlyNPCs" and "0" or nil end
    Route:Current()
    expect(#said).to_equal(1)
    api.GetCVar = function() return cvar end
  end)
end)

describe("The step text says each thing once", function()
  local MEANWHILE =
    "Grull Hawkwind is not here (escort under way or respawning). Meanwhile: Talk to Chief Hawkwind - Accept 752"
  local function plainStep(text, elements)
    return { id = "x", guide = "g", index = 1, text = text, elements = elements, guards = {}, warnings = {} }
  end
  local cases = {
    {
      "an absent giver's meanwhile stop quotes the next step once",
      function()
        showFriendlyPlate()
        Route:Current()
        now = now + 15
        return Route:Current().value
      end,
      MEANWHILE,
    },
    {
      "an inserted stop whose reason repeats its text",
      function()
        return ns.RoutePort.Inserted(
          "tauracle:test",
          "On the way",
          "Kill Plainstriders",
          "Kill Plainstriders (on your way)",
          nil,
          {}
        )
      end,
      "Kill Plainstriders (on your way)",
    },
    {
      "a guide step's text and its quest stay",
      function()
        return plainStep("Talk to Grull Hawkwind", { { kind = "accept", questId = 747, text = "Accept 747" } })
      end,
      "Talk to Grull Hawkwind - Accept 747",
    },
    {
      "a guide step whose text is its quest's",
      function() return plainStep("Accept 747", { { kind = "accept", questId = 747, text = "Accept 747" } }) end,
      "Accept 747",
    },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      reset()
      expect(Route:View(case[2]()).text).to_equal(case[3])
    end)
  end
end)
