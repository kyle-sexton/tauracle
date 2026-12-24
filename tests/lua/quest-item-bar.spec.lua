-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Automation/Helpers.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
TauracleJournal = nil
api.Now = function() return 1 end
ns.Journal:Init()
local Helpers = ns.Facade.Helpers
local clientSpecialItems, clientTrackerQuests = api.QuestLogSpecialItems, api.TrackerQuests

local HORDE, ALLIANCE = { quest = 881, item = 10327 }, { quest = 4763, item = 12346 }
local SHARD = { quest = 6981, item = 10441 }

local function input(t)
  local items = t.questItems or {}
  return {
    bag = t.bag or {},
    log = t.log or {},
    special = t.special or {},
    route = t.route,
    hidden = t.hidden,
    limit = t.limit or 4,
    showTracked = t.showTracked,
    tracker = t.tracker,
    questItems = function(id) return items[id] end,
    startQuest = function(id) return (t.starts or {})[id] end,
    questName = function(id) return (t.names or {})[id] end,
    completed = function(id) return (t.completed or {})[id] == true end,
    distance = function(id) return (t.distance or {})[id] end,
  }
end

local function ids(list)
  local out = {}
  for i, e in ipairs(list) do
    out[i] = e.itemId .. ":" .. e.role
  end
  return out
end

local function shown(t) return ids((Helpers.QuestItems(input(t)))) end

local function check(cases)
  for _, c in ipairs(cases) do
    it(c.name, function() expect(shown(c.t)).to_equal(c.want) end)
  end
end

local function itemOf(side, role) return { [side.quest] = { { itemId = side.item, role = role } } } end

describe("Which bag items the quest item bar shows", function()
  local cases = {
    {
      name = "the route step's item, first even when another quest is nearer",
      t = {
        route = { itemId = HORDE.item, questId = HORDE.quest, text = "Use the horn" },
        bag = { { id = HORDE.item, spell = "Horn" }, { id = ALLIANCE.item, spell = "Fill" } },
        log = { { id = HORDE.quest, title = "Echeyakee" }, { id = ALLIANCE.quest, title = "The Blackwood Corrupted" } },
        questItems = itemOf(ALLIANCE, "source"),
        distance = { [ALLIANCE.quest] = 0.0001 },
      },
      want = { HORDE.item .. ":route", ALLIANCE.item .. ":source" },
    },
    {
      name = "an objective item with a use spell for a quest in the log",
      t = {
        bag = { { id = ALLIANCE.item, spell = "Fill" } },
        log = { { id = ALLIANCE.quest, title = "The Blackwood Corrupted" } },
        questItems = itemOf(ALLIANCE, "objective"),
      },
      want = { ALLIANCE.item .. ":objective" },
    },
    {
      name = "no objective item without a use spell",
      t = {
        bag = { { id = ALLIANCE.item } },
        log = { { id = ALLIANCE.quest } },
        questItems = itemOf(ALLIANCE, "objective"),
      },
      want = {},
    },
    {
      name = "no item for a quest that is not in the log",
      t = {
        bag = { { id = HORDE.item, spell = "Horn" } },
        log = { { id = ALLIANCE.quest } },
        questItems = itemOf(HORDE, "objective"),
      },
      want = {},
    },
    {
      name = "no item for a quest already complete in the log",
      t = {
        bag = { { id = HORDE.item, spell = "Horn" } },
        log = { { id = HORDE.quest, complete = true } },
        questItems = itemOf(HORDE, "objective"),
      },
      want = {},
    },
    {
      name = "an item the client says starts a quest not yet taken, with no use spell",
      t = {
        bag = { { id = SHARD.item, questId = SHARD.quest, active = false } },
        names = { [SHARD.quest] = "The Glowing Shard" },
      },
      want = { SHARD.item .. ":start" },
    },
    {
      name = "an item QuestieDB says starts a quest, when the client names none",
      t = { bag = { { id = SHARD.item } }, starts = { [SHARD.item] = SHARD.quest } },
      want = { SHARD.item .. ":start" },
    },
    {
      name = "no quest starter once its quest is done",
      t = { bag = { { id = SHARD.item, questId = SHARD.quest, active = false } }, completed = { [SHARD.quest] = true } },
      want = {},
    },
    {
      name = "no quest starter whose quest is already in the log",
      t = { bag = { { id = SHARD.item } }, starts = { [SHARD.item] = SHARD.quest }, log = { { id = SHARD.quest } } },
      want = {},
    },
    {
      name = "the quest log's own usable item, with Also show items the quest tracker shows on",
      t = {
        bag = { { id = HORDE.item } },
        log = { { id = HORDE.quest } },
        special = { [HORDE.quest] = HORDE.item },
        showTracked = true,
      },
      want = { HORDE.item .. ":log" },
    },
    {
      name = "no item hidden with a right-click",
      t = {
        bag = { { id = ALLIANCE.item, spell = "Fill" } },
        log = { { id = ALLIANCE.quest } },
        hidden = { [tostring(ALLIANCE.item)] = true },
        questItems = itemOf(ALLIANCE, "objective"),
      },
      want = {},
    },
  }
  check(cases)

  for _, f in ipairs({ { "Horde", HORDE }, { "Alliance", ALLIANCE } }) do
    it("shows a " .. f[1] .. " quest's item the same way", function()
      local list = Helpers.QuestItems(input({
        bag = { { id = f[2].item, spell = "Use" } },
        log = { { id = f[2].quest, title = f[1] .. " quest" } },
        questItems = itemOf(f[2], "spell"),
      }))
      expect({ list[1].itemId, list[1].questId, list[1].title, list[1].role }).to_equal({
        f[2].item,
        f[2].quest,
        f[1] .. " quest",
        "spell",
      })
    end)
  end

  it(
    "orders the route item, then the nearest quests, then the rest by log order, then quest starters, and cuts to the button count",
    function()
      local bag, log, questItems = {}, {}, {}
      for i = 1, 4 do
        bag[i] = { id = 100 + i, spell = "Use" }
        log[i] = { id = 200 + i }
        questItems[200 + i] = { { itemId = 100 + i, role = "objective" } }
      end
      bag[5] = { id = 300, questId = 400, active = false }
      bag[6] = { id = 500, spell = "Use" }
      local t = {
        bag = bag,
        log = log,
        questItems = questItems,
        distance = { [202] = 0.04, [204] = 0.01 },
        route = { itemId = 500 },
        limit = 3,
      }
      local list, total = Helpers.QuestItems(input(t))
      expect({ ids(list), total }).to_equal({ { "500:route", "104:objective", "102:objective" }, 6 })
      t.limit = 6
      expect(shown(t)).to_equal({
        "500:route",
        "104:objective",
        "102:objective",
        "101:objective",
        "103:objective",
        "300:start",
      })
    end
  )

  it("measures each quest by its nearest open objective point on the player's map only", function()
    local open = {
      {
        quest = { id = 1 },
        objective = { points = { { uiMapId = 10, x = 0.5, y = 0.5 }, { uiMapId = 10, x = 0.2, y = 0.1 } } },
      },
      { quest = { id = 1 }, objective = { points = { { uiMapId = 10, x = 0.1, y = 0.1 } } } },
      { quest = { id = 2 }, objective = { points = { { uiMapId = 11, x = 0.1, y = 0.1 } } } },
    }
    local d = Helpers.Distances(open, 10, 0.1, 0.2)
    expect({ string.format("%.4f", d[1]), d[2] }).to_equal({ "0.0100", nil })
    expect(Helpers.Distances(open, nil)).to_equal({})
  end)
end)

describe("Which items the bar leaves to the game's quest tracker", function()
  local objective = itemOf(ALLIANCE, "objective")
  local bag, log =
    { { id = ALLIANCE.item, spell = "Fill" } }, { { id = ALLIANCE.quest, title = "The Blackwood Corrupted" } }
  local special, watched = { [ALLIANCE.quest] = ALLIANCE.item }, { [ALLIANCE.quest] = true }
  local cases = {
    {
      name = "leaves out an item the tracker shows (its quest watched)",
      t = { bag = bag, log = log, questItems = objective, special = special, tracker = watched },
      want = {},
    },
    {
      name = "shows the log's item for a quest the tracker does not show (not watched)",
      t = { bag = bag, log = log, questItems = objective, special = special, tracker = {} },
      want = { ALLIANCE.item .. ":objective" },
    },
    {
      name = "shows an item the quest log does not name",
      t = { bag = bag, log = log, questItems = objective, special = {}, tracker = watched },
      want = { ALLIANCE.item .. ":objective" },
    },
    {
      name = "always shows the route step's item, even when the tracker shows it",
      t = {
        route = { itemId = HORDE.item, questId = HORDE.quest },
        bag = { { id = HORDE.item, spell = "Horn" } },
        log = { { id = HORDE.quest } },
        special = { [HORDE.quest] = HORDE.item },
        tracker = { [HORDE.quest] = true },
      },
      want = { HORDE.item .. ":route" },
    },
    {
      name = "shows an item the tracker shows with Also show items the quest tracker shows on",
      t = { bag = bag, log = log, questItems = objective, special = special, tracker = watched, showTracked = true },
      want = { ALLIANCE.item .. ":objective" },
    },
    {
      name = "leaves out the quest log's own item while the tracker shows it",
      t = {
        bag = { { id = HORDE.item } },
        log = { { id = HORDE.quest } },
        special = { [HORDE.quest] = HORDE.item },
        tracker = { [HORDE.quest] = true },
      },
      want = {},
    },
  }
  check(cases)

  it("treats every item as not on the tracker on a client without GetQuestLogSpecialItemInfo", function()
    local saved = GetQuestLogSpecialItemInfo
    ns.TestGlobals.GetQuestLogSpecialItemInfo = nil
    local none = clientSpecialItems()
    ns.TestGlobals.GetQuestLogSpecialItemInfo = saved
    expect(shown({ bag = bag, log = log, questItems = objective, special = none, tracker = watched })).to_equal({
      ALLIANCE.item .. ":objective",
    })
  end)

  it("shows the item on a client without C_QuestLog.GetQuestWatchType", function()
    local saved = C_QuestLog
    ns.TestGlobals.C_QuestLog = {}
    local tracker = clientTrackerQuests({ ALLIANCE.quest })
    ns.TestGlobals.C_QuestLog = saved
    expect(shown({ bag = bag, log = log, questItems = objective, special = special, tracker = tracker })).to_equal({
      ALLIANCE.item .. ":objective",
    })
  end)
end)

describe("What a quest item button's tooltip and the Now tab say", function()
  it("names the quest and what to do, and how to hide the item", function()
    expect(
      Helpers.TipLines({ role = "objective", title = "The Blackwood Corrupted" }, { "Filled Cleansing Bowl: 0/1" })
    ).to_equal({
      "Tauracle: for The Blackwood Corrupted.",
      "Click it to use it for the objective.",
      "Still to do: Filled Cleansing Bowl: 0/1",
      "Right-click: hide it from this bar. Turn the bar off on the Now tab or in Settings, Automation.",
    })
    expect(Helpers.TipLines({ role = "start", title = "The Glowing Shard" })).to_equal({
      "Tauracle: click it to start the quest The Glowing Shard.",
      "Right-click: hide it from this bar. Turn the bar off on the Now tab or in Settings, Automation.",
    })
    expect(Helpers.TipLines({ role = "route", text = "Use the horn at the cave." })[1]).to_equal(
      "Route step: Use the horn at the cave."
    )
  end)

  it("names the bar, where it is and its items, the ones that do not fit, or that it is off", function()
    local names = { [10327] = "Horn of Echeyakee" }
    local function nameOf(id) return names[id] end
    local where = "Quest item bar (right of the step frame unless you dragged it): "
    expect(
      Helpers.NowLines(
        true,
        { { itemId = 10327, role = "route" }, { itemId = 10441, role = "start", title = "The Glowing Shard" } },
        5,
        nameOf
      )
    ).to_equal({
      where
        .. "Horn of Echeyakee (route step), item 10441 (starts The Glowing Shard). 3 more do not fit: raise Quest item bar buttons in Settings, Automation.",
    })
    expect(Helpers.NowLines(true, {}, 0, nameOf)).to_equal({
      "Quest item bar (right of the step frame unless you dragged it): hidden until a usable quest item the quest tracker does not show is in your bags.",
    })
    expect(Helpers.NowLines(false, {}, 0, nameOf)).to_equal({
      "Quest item bar: off. Turn it on below or in Settings, Automation, Quest item bar.",
    })
  end)
end)

describe("The quest item bar in the game", function()
  local game = { combat = false, bag = {}, log = {} }
  local frames = {}
  api.InCombat = function() return game.combat end
  api.After = function() end
  api.ItemCount = function() return 0 end
  api.ItemIcon = function() return 1 end
  api.BagItems = function() return game.bag end
  api.QuestLogEntries = function() return game.log end
  api.QuestLogSpecialItems = function() return game.special or {} end
  api.TrackerQuests = function(questIds)
    local out = {}
    for _, id in ipairs(questIds) do
      out[id] = (game.watched or {})[id]
    end
    return out
  end
  api.ItemName = function() return nil end
  api.QuestObjectives = function() return {} end
  api.PlayerMapPosition = function() return nil end
  api.IsQuestCompleted = function() return false end
  api.Global = function() return {} end
  api.CreateFrame = function(_, name)
    local f = { attributes = {}, shown = false, scripts = {}, name = name }
    local mt = {
      __index = function()
        return function() end
      end,
    }
    f.SetAttribute = function(self, k, v) self.attributes[k] = v end
    f.SetScript = function(self, k, fn) self.scripts[k] = fn end
    f.Show = function(self) self.shown = true end
    f.Hide = function(self) self.shown = false end
    f.IsShown = function(self) return self.shown end
    f.IsUserPlaced = function() return false end
    f.CreateTexture = function() return setmetatable({}, mt) end
    frames[#frames + 1] = f
    return setmetatable(f, mt)
  end
  local registry = ns.SourceRegistry.New()
  registry:Register({
    id = "Fixture",
    trust = "verified",
    probe = function() return true, "ok" end,
    provides = {
      QuestSource = {
        QuestItems = function(_, id)
          return id == ALLIANCE.quest and { { itemId = ALLIANCE.item, role = "objective" } } or nil
        end,
      },
    },
  })
  registry:Load()
  ns.Sources = registry

  it("changes nothing in combat and shows the items once combat ends", function()
    game.bag = { { id = ALLIANCE.item, spell = "Fill" } }
    game.log = { { id = ALLIANCE.quest, title = "The Blackwood Corrupted" } }
    game.combat = true
    Helpers:Refresh()
    expect(Helpers.buttons == nil or Helpers.buttons[1] == nil).to_equal(true)
    game.combat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect({ Helpers.bar.shown, Helpers.buttons[1].shown, Helpers.buttons[1].name, Helpers.buttons[1].attributes }).to_equal({
      true,
      true,
      "TauracleQuestItemButton",
      { type1 = "item", item = "item:" .. ALLIANCE.item },
    })
  end)

  it("hides an item on right-click and the bar with it when nothing is left", function()
    Helpers.buttons[1].scripts.PostClick(Helpers.buttons[1], "LeftButton")
    expect(ns.Settings:Get("questItemBar.hidden")).to_equal({})
    Helpers.buttons[1].scripts.PostClick(Helpers.buttons[1], "RightButton")
    expect(ns.Settings:Get("questItemBar.hidden")).to_equal({ [tostring(ALLIANCE.item)] = true })
    Helpers:Refresh()
    expect({ Helpers.bar.shown, Helpers.buttons[1].shown }).to_equal({ false, false })
    ns.Settings:Set("questItemBar.hidden", {})
  end)

  it("shows no more buttons than the setting allows", function()
    game.bag = {
      { id = ALLIANCE.item, spell = "Fill" },
      { id = 1, questId = 11, active = false },
      { id = 2, questId = 12, active = false },
    }
    ns.Settings:Set("questItemBarSize", "2")
    Helpers:Refresh()
    expect({
      Helpers.buttons[1].shown,
      Helpers.buttons[2].shown,
      Helpers.buttons[2].name,
      Helpers.buttons[3] == nil,
      Helpers.total,
    }).to_equal({ true, true, "TauracleQuestItemButton2", true, 3 })
    ns.Settings:Set("questItemBarSize", "4")
  end)

  it(
    "stays hidden when the tracker shows its only item, and shows it with the setting on or once the quest is unwatched",
    function()
      game.bag = { { id = ALLIANCE.item, spell = "Fill" } }
      game.special, game.watched = { [ALLIANCE.quest] = ALLIANCE.item }, { [ALLIANCE.quest] = true }
      Helpers:Refresh()
      expect({ Helpers.bar.shown, Helpers.total }).to_equal({ false, 0 })
      ns.Settings:Set("questItemBarTracked", true)
      Helpers:Refresh()
      expect({ Helpers.bar.shown, Helpers.buttons[1].attributes.item }).to_equal({ true, "item:" .. ALLIANCE.item })
      ns.Settings:Set("questItemBarTracked", false)
      game.watched = nil
      Helpers:Refresh()
      expect(Helpers.bar.shown).to_equal(true)
      game.special = nil
    end
  )

  it("turns the bar off and on from the Now tab in one click, saying where to turn it back on", function()
    local section = Helpers:NowSections()[1]
    expect(section.actions[1].label).to_equal("Turn off quest item bar")
    section.actions[1].run()
    expect(ns.Features:IsOn("questItemButton")).to_equal(false)
    section = Helpers:NowSections()[1]
    expect({ section.lines[1], section.actions[1].label }).to_equal({
      "Quest item bar: off. Turn it on below or in Settings, Automation, Quest item bar.",
      "Turn on quest item bar",
    })
    section.actions[1].run()
    expect(ns.Features:IsOn("questItemButton")).to_equal(true)
  end)
end)
