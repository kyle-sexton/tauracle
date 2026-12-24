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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/LogView.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

local ns = __addon_ns
local api = ns.ClientApi
api.PlayerLevel = function() return 5 end
api.PlayerFaction = function() return "Alliance" end
api.SkillRank = function() return nil end
local completed, inLog = { [10] = true }, { [11] = true }
api.Now = function() return 1 end
api.PlayerRaceId = function() return 4 end
api.PlayerClassId = function() return 11 end
api.IsQuestCompleted = function(id) return completed[id] == true end
api.IsQuestInLog = function(id) return inLog[id] == true end
api.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end

TauracleJournal = nil
ns.Journal:Init()
api.InCombat = function() return false end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local function quest(id, fields)
  local q =
    { id = id, name = "Quest " .. id, level = 5, requiredLevel = 1, starts = { { uiMapId = 1438, x = 0.5, y = 0.5 } } }
  for k, v in pairs(fields or {}) do
    q[k] = v
  end
  return q
end

local catalog = {
  quest(1),
  quest(2, { level = 60 }),
  quest(10),
  quest(11),
  quest(12, { races = 1 }),
  quest(13, { classes = 1024 }),
  quest(14, { preQuestSingle = { 99, 10 } }),
  quest(15, { preQuestSingle = { 98 } }),
  quest(16, { preQuestGroup = { 10, 98 } }),
}

local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Snapshot",
  trust = "verified",
  probe = function() return true end,
  provides = { QuestSource = { QuestsOn = function(_, map) return map == 1438 and catalog or nil end } },
})
registry:Load()
ns.Sources = registry

local function ids(list)
  local out = {}
  for i, sourced in ipairs(list) do
    out[i] = sourced.value.id
  end
  return out
end

describe("Quests service", function()
  it(
    "lists every available quest on the map, low and high level alike",
    function() expect(ids(Tauracle.Quests:AvailableOn(1438))).to_equal({ 1, 2, 13, 14 }) end
  )

  it("tags each quest with the source and trust it came from", function()
    local first = Tauracle.Quests:AvailableOn(1438)[1]
    expect(first.provenance).to_equal({ sourceId = "Snapshot", trust = "verified", field = "QuestsOn" })
  end)

  it(
    "returns an empty list for a map no source knows",
    function() expect(#Tauracle.Quests:AvailableOn(9999)).to_equal(0) end
  )
end)

describe("Quest log triage", function()
  local log, complete, rewards = {}, {}, {}
  local Q = {}
  local function entry(id, fields)
    local q = {
      id = id,
      name = "Quest " .. id,
      level = 22,
      classes = 0,
      races = 0,
      sort = 14,
      startItems = {},
      objectives = {},
      ends = {},
    }
    for k, v in pairs(fields) do
      q[k] = v
    end
    Q[id] = q
    log[#log + 1] = id
  end
  local base = {}
  local followers = {}
  local used = {}
  local triageSources = ns.SourceRegistry.New()
  triageSources:Register({
    id = "Snapshot",
    trust = "verified",
    probe = function() return true end,
    provides = {
      QuestSource = {
        Quest = function(_, id) return Q[id] end,
        Rules = function(_, id) return { skill = Q[id] and Q[id].skill } end,
        Xp = function(_, id) return Q[id] and base[id] and { level = Q[id].level, xp = base[id] } or nil end,
        Followers = function(_, id) return followers[id] or {} end,
      },
    },
  })
  triageSources:Load()

  local function point(x, y) return { uiMapId = 1413, x = x, y = y } end
  entry(865, { name = "Raptor Horns", level = 18, ends = { point(0.5, 0.1) } })
  entry(819, { name = "Chen's Empty Keg", level = 15, ends = { point(5, 5) } })
  entry(99048, { name = "A Missing Hand", level = 9, objectives = { { points = { point(3, 3) } } } })
  entry(97485, { name = "Traditions of the Bluff", level = 10 })
  entry(96646, { name = "Camping 101: Cooking", level = 6, sort = -666 })
  entry(6128, { name = "Gathering the Cure", level = 14, classes = 1024, sort = -263 })
  entry(871, { name = "Disrupt the Attacks", level = 22 })
  entry(500, { name = "Low But Leads On", level = 9 })
  entry(501, { name = "On the Route", level = 30 })
  entry(460, { name = "Resting in Pieces", level = 17, ends = { { uiMapId = 1421, x = 9, y = 9 } } })
  entry(99049, { name = "A Missing Hand", level = 9, ends = { { uiMapId = 1411, x = 0.5, y = 0 } } })
  base = { [865] = 1450, [99048] = 100, [871] = 1500, [500] = 100 }
  complete = { [865] = true, [819] = true, [460] = true, [99049] = true }
  local MAPS = { [1413] = "The Barrens", [1421] = "Silverpine Forest", [1411] = "Durotar" }
  followers = { [500] = { 501 } }
  used = { [501] = true }

  local function setup()
    ns.Sources = triageSources
    api.PlayerLevel = function() return 24 end
    api.PlayerXP = function() return 0, 18000 end
    api.QuestGreenRange = function() return 7 end
    api.MaxLevel = function() return 60 end
    api.PlayerRaceId = function() return 6 end
    api.PlayerClassId = function() return 11 end
    api.QuestLogIds = function() return log end
    api.IsQuestComplete = function(id) return complete[id] == true end
    api.IsQuestCompleted = function() return false end
    api.QuestObjectives = function() return {} end
    api.QuestLogRewards = function(id) return rewards[id] or { links = {}, missing = 0, money = 0 } end
    api.ItemQuality = function() return 2 end
    api.ItemSellPrice = function() return 0 end
    api.ItemName = function(link) return link end
    api.MapToWorld = function(map, x, y) return x * 1000, y * 1000, map == 1411 and 2 or 1 end
    api.MapName = function(map) return MAPS[map] end
    api.PlayerMapId = function() return 1413 end
    api.MapZone = function(map) return map end
    api.PlayerWorldPosition = function() return 0, 0, 1 end
    ns.Facade.Route = {
      Uses = function() return used end,
      Path = function() return { { x = 0, y = 0, inst = 1 }, { x = 1000, y = 0, inst = 1 } } end,
    }
  end

  local function bucketOf(triage, id)
    for _, bucket in ipairs({ "turnin", "elsewhere", "keep", "abandon" }) do
      for _, row in ipairs(triage[bucket]) do
        if row.id == id then return bucket, row.reason end
      end
    end
  end

  local function sorted(t, id) return table.concat({ bucketOf(t, id) }, ": ") end

  local function entries(kind)
    local out = {}
    for _, e in ipairs(TauracleJournal.entries) do
      if e.kind == kind then out[#out + 1] = e end
    end
    return out
  end

  local function truncateLog(n)
    for i = #log, n + 1, -1 do
      log[i] = nil
    end
  end

  it("sorts each quest in the log into Turn in, Keep or Abandon, with a reason", function()
    setup()
    local t = Tauracle.Quests:Triage()
    expect(sorted(t, 865)).to_equal("turnin: " .. "on the way (about 20 yd off the route)")
    expect(sorted(t, 819)).to_equal("turnin: " .. "ready: turn in at The Barrens")
    expect(sorted(t, 460)).to_equal("elsewhere: " .. "ready: turn in at Silverpine Forest")
    expect(sorted(t, 99049)).to_equal("elsewhere: " .. "ready: turn in at Durotar")
    expect(sorted(t, 99048)).to_equal("abandon: " .. "grey, 50 xp, off the route")
    expect(sorted(t, 97485)).to_equal("abandon: " .. "grey, off the route")
    expect(sorted(t, 96646)).to_equal("keep: " .. "profession unlock")
    expect(sorted(t, 6128)).to_equal("keep: " .. "class quest")
    expect(sorted(t, 871)).to_equal("keep: " .. "worth 1500 xp")
    expect(sorted(t, 500)).to_equal("keep: " .. "leads to On the Route, on the route")
    expect(sorted(t, 501)).to_equal("keep: " .. "on the route")
  end)

  it("keeps a gray quest whose reward is an upgrade or not loaded yet", function()
    setup()
    ns.Facade.Gear = { EvaluateItem = function(_, link) return { isUpgrade = link == "[Cloak]" } end }
    local n = #log
    entry(600, { name = "Gray With A Cloak", level = 9 })
    entry(601, { name = "Gray Not Loaded", level = 9 })
    rewards[600] = { links = { "[Cloak]" }, missing = 0, money = 0 }
    rewards[601] = { links = {}, missing = 1, money = 0 }
    local t = Tauracle.Quests:Triage()
    expect(sorted(t, 600)).to_equal("keep: reward [Cloak] is an upgrade")
    expect(sorted(t, 601)).to_equal("keep: reward not known yet")
    expect(t.waiting).to_equal(true)
    ns.Facade.Gear = nil
    truncateLog(n)
  end)

  it(
    "judges a reward against the gear worn now, so one that became or stopped being an upgrade moves its quest",
    function()
      setup()
      local upgrade = false
      ns.Facade.Gear = { EvaluateItem = function() return { isUpgrade = upgrade } end }
      local n = #log
      entry(602, { name = "Gray With Mail", level = 9 })
      rewards[602] = { links = { "[Mail]" }, missing = 0, money = 0 }
      local seen = {}
      for i, now in ipairs({ false, true, false }) do
        upgrade = now
        seen[i] = sorted(Tauracle.Quests:Triage(), 602)
      end
      ns.Facade.Gear = nil
      truncateLog(n)
      expect(seen).to_equal({
        "abandon: grey, off the route",
        "keep: reward [Mail] is an upgrade",
        "abandon: grey, off the route",
      })
    end
  )

  it(
    "keeps a quest whose reward becomes an upgrade at a later level, naming the one that fits now when there is one",
    function()
      setup()
      local verdicts = { ["[Later]"] = { isUpgrade = false, fromLevel = 35 }, ["[Now]"] = { isUpgrade = true } }
      ns.Facade.Gear = { EvaluateItem = function(_, link) return verdicts[link] end }
      local n = #log
      entry(603, { name = "Gray With A Later Chest", level = 9 })
      entry(604, { name = "Gray With Both", level = 9 })
      rewards[603] = { links = { "[Later]" }, missing = 0, money = 0 }
      rewards[604] = { links = { "[Later]", "[Now]" }, missing = 0, money = 0 }
      local t = Tauracle.Quests:Triage()
      ns.Facade.Gear = nil
      truncateLog(n)
      expect(sorted(t, 603)).to_equal("keep: reward [Later] is an upgrade from level 35")
      expect(sorted(t, 604)).to_equal("keep: reward [Now] is an upgrade")
    end
  )

  it(
    "keeps a quest whose reward the score cannot settle: a trinket, an effect or a weapon of the other handedness",
    function()
      setup()
      local verdicts = {
        ["[Charm]"] = { isUpgrade = false, usable = true, trinket = true },
        ["[Dirk]"] = { isUpgrade = false, usable = true, unsettled = true },
        ["[Libram]"] = { isUpgrade = false, usable = false, trinket = true },
        ["[Rag]"] = { isUpgrade = false, usable = true },
      }
      ns.Facade.Gear = { EvaluateItem = function(_, link) return verdicts[link] end }
      local n, seen = #log, {}
      for i, link in ipairs({ "[Charm]", "[Dirk]", "[Libram]", "[Rag]" }) do
        entry(610 + i, { name = "Gray", level = 9 })
        rewards[610 + i] = { links = { link }, missing = 0, money = 0 }
        seen[i] = sorted(Tauracle.Quests:Triage(), 610 + i)
        truncateLog(n)
      end
      ns.Facade.Gear = nil
      expect(seen).to_equal({
        "keep: reward [Charm] may be better than its score says",
        "keep: reward [Dirk] may be better than its score says",
        "abandon: grey, off the route",
        "abandon: grey, off the route",
      })
    end
  )

  it(
    "keeps a low quest of a dungeon, for the same finisher, as one it keeps inside, and none for sharing an outdoor zone",
    function()
      setup()
      local n, zones = #log, ns.Zones
      ns.Zones = { UiMap = function(_, area) return ({ [719] = 221, [405] = 1443, [718] = 279 })[area] end }
      local far, inside, desolace =
        { uiMapId = 1413, x = 9, y = 9 }, { uiMapId = 221, x = -9, y = -9 }, { uiMapId = 1443, x = 0.394, y = 0.948 }
      local function add(id, name, level, sort, finisher, at)
        entry(id, {
          name = name,
          level = level,
          sort = sort,
          finishers = { finisher },
          objectives = { { points = { at } } },
          ends = { far },
        })
      end
      add(7101, "The Essence of Aku'Mai", 9, 719, 12736, far)
      add(7102, "Allegiance to the Old Gods", 22, 719, 12736, inside)
      add(7103, "Same Dungeon, Other Finisher", 9, 719, 4787, inside)
      add(7104, "Same Finisher, Other Place", 9, 331, 12736, far)
      add(7105, "Khan Shaka", 22, 405, 5398, desolace)
      add(7106, "Khan Hratha", 9, 405, 5398, { uiMapId = 1443, x = 0.292, y = 0.504 })
      add(7107, "First Of Two Low Ones", 9, 718, 3430, { uiMapId = 279, x = -9, y = -9 })
      add(7108, "Second Of Two Low Ones", 9, 718, 3430, { uiMapId = 279, x = -9, y = -9 })
      base[7102], base[7105] = 2650, 2650
      local function judge()
        local t, got = Tauracle.Quests:Triage(), {}
        for id = 7101, 7108 do
          got[#got + 1] = sorted(t, id)
        end
        return got
      end
      local got = judge()
      api.QuestObjectives = function(id)
        return id == 7102 and { { fulfilled = 1, required = 1, finished = true } } or {}
      end
      local after = judge()[1]
      ns.Zones = zones
      truncateLog(n)
      expect(got).to_equal({
        "keep: done with Allegiance to the Old Gods: same dungeon and turn-in",
        "keep: worth 2650 xp",
        "abandon: grey, off the route",
        "abandon: grey, off the route",
        "keep: worth 2650 xp",
        "abandon: grey, off the route",
        "abandon: grey, off the route",
        "abandon: grey, off the route",
      })
      expect(after).to_equal("abandon: grey, off the route")
    end
  )

  it(
    "keeps a quest it would abandon when its open objectives or turn-in are on the way, in Horde and Alliance zones",
    function()
      setup()
      MAPS[1440], MAPS[1436] = "Ashenvale", "Westfall"
      local nearAsh, farAsh, nearWest, farWest =
        { uiMapId = 1440, x = 0.5, y = 0.1 },
        { uiMapId = 1440, x = 3, y = 3 },
        { uiMapId = 1436, x = 0.5, y = 0.1 },
        { uiMapId = 1436, x = 3, y = 3 }
      local progress = {
        [7001] = { { fulfilled = 9, required = 20, finished = false } },
        [7007] = { { fulfilled = 5, required = 5, finished = true }, { fulfilled = 0, required = 8, finished = false } },
      }
      api.QuestObjectives = function(id) return progress[id] or {} end
      local n = #log
      entry(
        7001,
        { name = "Naga at the Zoram Strand", level = 9, objectives = { { points = { nearAsh } } }, ends = { farAsh } }
      )
      entry(
        7002,
        { name = "Gray Turn-in On The Way", level = 9, objectives = { { points = { farAsh } } }, ends = { nearAsh } }
      )
      entry(7003, { name = "Gray Far Away", level = 9, objectives = { { points = { farWest } } }, ends = { farWest } })
      entry(
        7004,
        { name = "Low Xp On The Way", level = 20, objectives = { { points = { nearWest } } }, ends = { farWest } }
      )
      entry(7005, { name = "Gray Class Quest", level = 9, classes = 1024, objectives = { { points = { farWest } } } })
      entry(
        7006,
        { name = "Gray From An Item", level = 9, startItems = { 1307 }, objectives = { { points = { farAsh } } } }
      )
      entry(
        7007,
        { name = "Done Part On The Way", level = 9, objectives = { { points = { nearAsh } }, { points = { farAsh } } } }
      )
      base[7004] = 400
      local t = Tauracle.Quests:Triage()
      expect({
        sorted(t, 7001),
        sorted(t, 7002),
        sorted(t, 7003),
        sorted(t, 7004),
        sorted(t, 7005),
        sorted(t, 7006),
        sorted(t, 7007),
      }).to_equal({
        "keep: 9/20 done, its objectives are on your way",
        "keep: its turn-in is on your way",
        "abandon: grey, off the route",
        "keep: its objectives are on your way",
        "keep: class quest",
        "keep: an item started it: abandoning loses it",
        "abandon: grey, off the route, 5/13 done",
      })
      truncateLog(n)
    end
  )

  it("reads an objective's progress from the log line that names it, not the line in its place", function()
    setup()
    api.QuestObjectives = function(id)
      return id == 7201
          and {
            { text = "Far Ore: 5/5", fulfilled = 5, required = 5, finished = true },
            { text = "Near Ore: 0/8", fulfilled = 0, required = 8, finished = false },
          }
        or {}
    end
    local n = #log
    entry(7201, {
      name = "Two Ores",
      level = 9,
      objectives = {
        { name = "Near Ore", points = { point(0.5, 0.1) } },
        { name = "Far Ore", points = { point(5, 5) } },
      },
    })
    local got = sorted(Tauracle.Quests:Triage(), 7201)
    truncateLog(n)
    expect(got).to_equal("keep: 5/13 done, its objectives are on your way")
  end)

  it("keeps every quest with no route to compare with", function()
    setup()
    ns.Facade.Route = nil
    expect({ bucketOf(Tauracle.Quests:Triage(), 99048) }).to_equal({ "keep", "no route to compare with" })
  end)

  it("journals one quest-triage entry when the sort changes, none when it stays the same", function()
    setup()
    Tauracle.Quests:Triage()
    local before = #entries("quest-triage")
    Tauracle.Quests:Triage()
    expect(#entries("quest-triage")).to_equal(before)
    complete[871] = true
    Tauracle.Quests:Triage()
    expect(#entries("quest-triage")).to_equal(before + 1)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ last.data.turnin, last.data.elsewhere, last.data.abandon }).to_equal({ 2, 3, 2 })
    complete[871] = nil
  end)

  local abandoned, asked, answer, combat, ctrl, said
  local function arm()
    setup()
    abandoned, asked, answer, combat, ctrl, said = {}, nil, true, false, false, {}
    api.InCombat = function() return combat end
    api.ModifierHeld = function() return ctrl end
    api.After = function(_, fn) fn() end
    api.IsQuestInLog = function(id)
      for _, q in ipairs(log) do
        if q == id then return true end
      end
      return false
    end
    api.AbandonQuest = function(id)
      abandoned[#abandoned + 1] = id
      for i, q in ipairs(log) do
        if q == id then
          table.remove(log, i)
          break
        end
      end
      return true
    end
    ns.Notices = { Say = function(_, text) said[#said + 1] = text end }
    Tauracle.Quests.confirm = function(text, yes, onAnswer)
      asked = { text = text, yes = yes }
      if answer ~= nil then onAnswer(answer) end
    end
  end
  local saved = {}
  for i, id in ipairs(log) do
    saved[i] = id
  end
  local function restore()
    truncateLog(0)
    for i, id in ipairs(saved) do
      log[i] = id
    end
  end

  it(
    "offers one button for the quests not worth finishing and, on one confirm listing them, abandons exactly those",
    function()
      arm()
      local before = #entries("quest-abandon")
      local action = Tauracle.Quests:AbandonAction(Tauracle.Quests:Triage())
      expect(action.label).to_equal("Abandon all not worth finishing (2)")
      action.run()
      expect(asked.yes).to_equal("Abandon 2")
      expect(asked.text).to_equal(
        "Abandon these quests? Their quest items go with them; you can take them again.\n\n"
          .. "[9] A Missing Hand: grey, 50 xp, off the route\n[10] Traditions of the Bluff: grey, off the route"
      )
      expect(abandoned).to_equal({ 99048, 97485 })
      local list = entries("quest-abandon")
      expect(#list - before).to_equal(2)
      expect({ list[#list].subject, list[#list].data.result, list[#list].data.name }).to_equal({
        "quest:97485",
        "abandoned",
        "Traditions of the Bluff",
      })
      expect(said[#said]).to_equal("Tauracle: abandoned 2 quests: A Missing Hand, Traditions of the Bluff")
      restore()
    end
  )

  it("abandons nothing on Not now", function()
    arm()
    answer = false
    Tauracle.Quests:OfferAbandon()
    expect(asked.yes).to_equal("Abandon 2")
    expect(abandoned).to_equal({})
    restore()
  end)

  it("in combat shows no confirm and abandons nothing, and says why", function()
    arm()
    combat = true
    expect(Tauracle.Quests:OfferAbandon()).to_equal("combat")
    expect(asked).to_be_nil()
    expect(abandoned).to_equal({})
    expect(said[1]).to_equal("Tauracle: quests are abandoned only out of combat.")
    local list = entries("quest-abandon")
    expect(list[#list].data.result).to_equal("combat")
    restore()
  end)

  it("skips while Ctrl is held, at the click and at the confirm", function()
    arm()
    ctrl = true
    expect(Tauracle.Quests:OfferAbandon()).to_equal("ctrl")
    expect(asked).to_be_nil()
    ctrl = false
    Tauracle.Quests.confirm = function(_, _, onAnswer)
      ctrl = true
      onAnswer(true)
    end
    Tauracle.Quests:OfferAbandon()
    expect(abandoned).to_equal({})
    restore()
  end)

  it("with the switch off offers no button and abandons nothing", function()
    arm()
    ns.Settings:Set("questAbandon", false)
    expect(Tauracle.Quests:AbandonAction(Tauracle.Quests:Triage())).to_be_nil()
    expect(Tauracle.Quests:OfferAbandon()).to_equal("off")
    expect(abandoned).to_equal({})
    ns.Settings:Reset("questAbandon")
    restore()
  end)

  it("keeps a quest that is worth finishing by the time of the confirm", function()
    arm()
    Tauracle.Quests.confirm = function(_, _, onAnswer)
      complete[99048] = true
      onAnswer(true)
    end
    Tauracle.Quests:OfferAbandon()
    expect(abandoned).to_equal({ 97485 })
    local list = entries("quest-abandon")
    expect({ list[#list - 1].subject, list[#list - 1].data.result }).to_equal({ "quest:99048", "kept" })
    complete[99048] = nil
    restore()
  end)

  local function rowOf(view, id)
    for _, g in ipairs(view.groups) do
      for _, q in ipairs(g.quests) do
        if q.id == id then return q end
      end
    end
  end

  local function rowsById()
    local rows = {}
    for _, r in ipairs(Tauracle.Quests:Triage().rows) do
      rows[r.id] = r
    end
    return rows
  end

  it("gives each quest row its zone, distance from the player, route order and difficulty color", function()
    setup()
    ns.Facade.Route.Uses = function() return used, nil, { [501] = 7 } end
    local rows = rowsById()
    local function view(r) return { r.zone, r.yards, r.rank, r.difficulty, r.complete } end
    expect({ view(rows[865]), view(rows[99048]), view(rows[460]), view(rows[99049]), view(rows[501]) }).to_equal({
      { "The Barrens", 510, nil, "easy", true },
      { "The Barrens", 4243, nil, "trivial", nil },
      { "Silverpine Forest", 12728, nil, "easy", true },
      { "Durotar", nil, nil, "trivial", true },
      { nil, nil, 7, "impossible", nil },
    })
    expect(#Tauracle.Quests:Triage().rows).to_equal(#log)
  end)

  it("names the zone its distance leads to, not the one the quest data files it in", function()
    setup()
    TauracleData = { zones = { [14] = { 1440 } } }
    MAPS[1440] = "Ashenvale"
    local rows = rowsById()
    expect({ rows[865].zone, rows[6128].zone }).to_equal({ "The Barrens", nil })
    TauracleData = nil
  end)

  it(
    "gives every row a keep toggle and, while the Abandon switch is on, an X; keeping takes it off the bulk button",
    function()
      arm()
      TauracleCharacter = {}
      local view = Tauracle.Quests:LogView(Tauracle.Quests:Triage())
      local hand = rowOf(view, 99048)
      expect({ view.abandonOn, hand.keep.on, hand.abandon ~= nil, hand.bucket }).to_equal({
        true,
        false,
        true,
        "abandon",
      })
      hand.keep.run()
      local t = Tauracle.Quests:Triage()
      view = Tauracle.Quests:LogView(t)
      expect({ rowOf(view, 99048).keep.on, rowOf(view, 99048).bucket, rowOf(view, 99048).kept }).to_equal({
        true,
        "keep",
        true,
      })
      expect(Tauracle.Quests:AbandonAction(t).label).to_equal("Abandon all not worth finishing (1)")
      Tauracle.Quests:OfferAbandon()
      expect(abandoned).to_equal({ 97485 })
      restore()
      rowOf(Tauracle.Quests:LogView(Tauracle.Quests:Triage()), 99048).keep.run()
      expect(sorted(Tauracle.Quests:Triage(), 99048)).to_equal("abandon: grey, 50 xp, off the route")
      local journal = entries("quest-keep")
      expect({ journal[#journal].subject, journal[#journal].data.kept }).to_equal({ "quest:99048", false })
      TauracleCharacter = {}
    end
  )

  it("hides every X with the Abandon switch off, keeping the keep toggle", function()
    arm()
    TauracleCharacter = { questsKept = { [99048] = true } }
    ns.Settings:Set("questAbandon", false)
    local view = Tauracle.Quests:LogView(Tauracle.Quests:Triage())
    expect({ view.abandonOn, rowOf(view, 97485).abandon, rowOf(view, 99048).keep.on }).to_equal({ false, nil, true })
    expect(Tauracle.Quests:OfferAbandonOne(rowOf(view, 97485))).to_equal("off")
    expect(abandoned).to_equal({})
    ns.Settings:Reset("questAbandon")
    TauracleCharacter = {}
    restore()
  end)

  it("abandons one quest from its X after a confirm naming it and what is lost, whatever its triage says", function()
    arm()
    TauracleCharacter = {}
    local row = rowOf(Tauracle.Quests:LogView(Tauracle.Quests:Triage()), 871)
    row.abandon.run()
    expect({ asked.text, asked.yes }).to_equal({
      "Abandon [22] Disrupt the Attacks?\n\nIts quest items go with it. You can take it again.",
      "Abandon",
    })
    expect(abandoned).to_equal({ 871 })
    local list = entries("quest-abandon")
    expect({ list[#list].subject, list[#list].data.result, list[#list].data.chosen }).to_equal({
      "quest:871",
      "abandoned",
      true,
    })
    answer = false
    rowOf(Tauracle.Quests:LogView(Tauracle.Quests:Triage()), 865).abandon.run()
    expect(abandoned).to_equal({ 871 })
    restore()
  end)

  it("journals the unchanged keep reason of a quest abandoned from its X while its xp is unknown", function()
    arm()
    TauracleCharacter = {}
    base[871] = nil
    rowOf(Tauracle.Quests:LogView(Tauracle.Quests:Triage()), 871).abandon.run()
    base[871] = 1500
    local list = entries("quest-abandon")
    expect({ list[#list].subject, list[#list].data.result, list[#list].data.reason }).to_equal({
      "quest:871",
      "abandoned",
      "not grey (level 22)",
    })
    restore()
  end)

  it("words the one-quest confirm by what abandoning loses", function()
    local cases = {
      {
        { name = "Raptor Horns", level = 18, complete = true },
        "Abandon [18] Raptor Horns?\n\nIt is finished: you lose the turn-in and its reward. You can take it again.",
      },
      {
        { name = "Naga", level = 9, done = 9, of = 20 },
        "Abandon [9] Naga?\n\nYou lose your progress (9/20 done) and its quest items. You can take it again.",
      },
      {
        { name = "Supplies", done = 0, of = 3 },
        "Abandon Supplies?\n\nIts quest items go with it. You can take it again.",
      },
    }
    for _, c in ipairs(cases) do
      expect(Tauracle.Quests.AbandonText(c[1])).to_equal(c[2])
    end
  end)

  it("keeps the chosen view and collapsed groups per character, until Reset view", function()
    setup()
    TauracleCharacter = {}
    local t = Tauracle.Quests:Triage()
    expect({ Tauracle.Quests:LogView(t).view, Tauracle.Quests:LogView(t).changed }).to_equal({ "next", false })
    Tauracle.Quests:SetView("zone")
    Tauracle.Quests:ToggleGroup("zone", "The Barrens")
    local view = Tauracle.Quests:LogView(t)
    local open = {}
    for _, g in ipairs(view.groups) do
      open[g.key] = g.open
    end
    expect({ TauracleCharacter.questView.view, view.view, view.changed, open["The Barrens"], open["Durotar"] }).to_equal({
      "zone",
      "zone",
      true,
      false,
      true,
    })
    TauracleCharacter.questLog = { quests = { { id = 1 } } }
    expect(Tauracle.Quests:LogView(t).view).to_equal("zone")
    Tauracle.Quests:ResetView()
    expect(#TauracleCharacter.questLog.quests).to_equal(1)
    expect({ TauracleCharacter.questView, Tauracle.Quests:LogView(t).view, Tauracle.Quests:LogView(t).changed }).to_equal({
      nil,
      "next",
      false,
    })
    Tauracle.Quests:SetView("byLatest")
    expect(Tauracle.Quests:LogView(t).view).to_equal("next")
    TauracleCharacter = {}
  end)

  it("skips a quest kept between the Abandon click and the confirm", function()
    arm()
    TauracleCharacter = {}
    Tauracle.Quests.confirm = function(_, _, onAnswer)
      Tauracle.Quests:Keep(99048, true)
      onAnswer(true)
    end
    Tauracle.Quests:OfferAbandon()
    expect(abandoned).to_equal({ 97485 })
    local list = entries("quest-abandon")
    expect({ list[#list - 1].subject, list[#list - 1].data.result }).to_equal({ "quest:99048", "kept" })
    TauracleCharacter = {}
    restore()
  end)
end)
