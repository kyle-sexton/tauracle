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
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Pins.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.PlayerLevel = function() return 30 end
api.PlayerFaction = function() return "Horde" end
api.QuestGreenRange = function() return 5 end
api.SkillRank = function() return nil end
api.MapType = function() return 3 end
api.QuestTagId = function() return nil end
api.MaxLevel = function() return 60 end
api.Now = function() return 7 end
api.InCombat = function() return false end
api.PlayerMapId = function() return 1438 end
api.PlayerRaceId = function() return 4 end
api.PlayerClassId = function() return 11 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.QuestLogIds = function() return { 5, 6 } end
api.After = function(_, fn) fn() end
api.IsQuestComplete = function(id) return id == 5 end
api.HasBit = function() return true end
local drawn, turnins = {}, {}
ns.MapPins.renderer = {
  Clear = function(_, layer)
    if layer == "turnins" then
      turnins = {}
    else
      drawn = {}
    end
  end,
  Draw = function(_, layer, pin)
    local list = layer == "turnins" and turnins or drawn
    list[#list + 1] = pin
  end,
}

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Snapshot",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      QuestsOn = function(_, map)
        if map == 1440 then
          return {
            {
              id = 4,
              name = "Read the Tome",
              level = 30,
              starts = { { uiMapId = 1440, x = 0.4, y = 0.4 } },
              startItem = {
                id = 6775,
                name = "Tome of Divinity",
                from = { { kind = "quest", name = "The Tome of Divinity" } },
                rewardOf = { 1641 },
              },
            },
          }
        end
        if map == 1439 then
          return {
            {
              id = 3,
              name = "Far Quest",
              level = 30,
              starts = { { uiMapId = 1439, x = 0.2, y = 0.2 } },
              startItem = {
                id = 1307,
                name = "Gold Pickup Schedule",
                from = { { kind = "npc", name = "Riverpaw Runt" }, { kind = "npc", name = "Riverpaw Outrunner" } },
              },
            },
          }
        end
        return { { id = 2, name = "Sharptalon's Claw", level = 30, starts = { { uiMapId = 1438, x = 0.5, y = 0.25 } } } }
      end,
      Xp = function(_, id)
        if id == 2 then return { level = 30, xp = 2000 } end
      end,
      Rules = function(_, id)
        if id == 2 then return { reputation = { { 76, 250 } }, children = { 6 } } end
        return {}
      end,
      Quest = function(_, id)
        return {
          id = id,
          name = "Quest " .. id,
          level = 7,
          starts = {},
          ends = { { uiMapId = 1438, x = 0.3, y = 0.4 }, { uiMapId = 1, x = 0, y = 0 } },
        }
      end,
    },
  },
})
registry:Load()
ns.Sources = registry

local function withView(fn)
  local view = {}
  local renderer = ns.MapPins.renderer
  ns.MapPins.renderer = {
    Clear = function(_, layer)
      if layer == "quests:view" then view = {} end
    end,
    Draw = function(_, layer, pin)
      if layer == "quests:view" then view[#view + 1] = pin end
    end,
  }
  local ok, err = pcall(fn, function() return view end)
  ns.MapPins.renderer = renderer
  if not ok then error(err, 0) end
end

describe("Quest pins", function()
  it(
    "draws a pin per quest start on the player's map, labeled with the quest level and the experience it gives",
    function()
      ns.QuestPins:Refresh()
      expect(#drawn).to_equal(1)
      expect(drawn[1].label).to_equal("30 2000xp")
      expect(drawn[1].title).to_equal("Sharptalon's Claw")
    end
  )

  it("records what it drew in the Journal", function()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("quest-pins")
    expect(last.data).to_equal({ uiMapId = 1438, count = 1, sample = { id = 2, level = 30, xp = 2000 } })
  end)

  it("names on its pin the class spell a quest teaches (Features/Training)", function()
    api.SpellName = function(id) return id == 5487 and "Bear Form" or nil end
    ns.Facade.Training = { TeachingQuests = function() return { [2] = 5487 } end }
    ns.QuestPins:Refresh()
    expect(drawn[1].title).to_equal("Sharptalon's Claw (teaches Bear Form)")
    ns.Facade.Training = nil
    ns.QuestPins:Refresh()
    expect(drawn[1].title).to_equal("Sharptalon's Claw")
  end)

  it("draws one pin, in the middle, for a quest whose item drops from a mob seen in many places", function()
    local real = ns.Facade.Quests.AvailableOn
    local function at(x, y, map) return { uiMapId = map or 1438, x = x, y = y } end
    local q = {
      id = 4881,
      name = "Assassination Plot",
      level = 28,
      startItem = { id = 12564, name = "Assassination Note" },
      starts = { at(0.1, 0.2), at(0.3, 0.3), at(0.2, 0.25), at(0.21, 0.25, 1439) },
    }
    ns.Facade.Quests.AvailableOn = function() return { { value = q, rules = {} } } end
    local pins = ns.QuestPins:PinsFor(1438)
    local tip = pins[1].lines()
    q.startItem = nil
    local every = ns.QuestPins:PinsFor(1438)
    ns.Facade.Quests.AvailableOn = real
    expect({ #pins, pins[1].point.x, #every }).to_equal({ 1, 0.2, 3 })
    expect(tip[3][1]).to_equal("The middle of 3 places it is seen")
  end)

  it("draws a turn-in pin on this map for each quest in the log that is ready to turn in", function()
    ns.QuestPins:RefreshTurnIns()
    expect(#turnins).to_equal(1)
    expect(turnins[1].key).to_equal("turnin:5:1438:0.300:0.400")
    expect(turnins[1].title).to_equal("Quest 5")
  end)

  it("redraws the turn-in pins when the quest log changes", function()
    turnins = {}
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#turnins).to_equal(1)
  end)

  it("still draws the quest pins when the turn-in pins fail", function()
    local logIds = api.QuestLogIds
    api.QuestLogIds = function() error("no quest log API") end
    drawn = {}
    ns.QuestPins:Refresh()
    api.QuestLogIds = logIds
    expect(#drawn).to_equal(1)
  end)

  it("redraws when the player changes zone", function()
    drawn = {}
    ns.Events:Dispatch("ZONE_CHANGED_NEW_AREA")
    expect(#drawn).to_equal(1)
  end)

  it("clears the quest and turn-in pins when its switch is off, and draws them again when on", function()
    ns.Features:Set("questPins", false)
    expect(#drawn).to_equal(0)
    expect(#turnins).to_equal(0)
    ns.Features:Set("questPins", true)
    expect(#drawn).to_equal(1)
    expect(#turnins).to_equal(1)
  end)

  it("tags the title, and lists the experience, the reputation and the quests it leads to in the tooltip", function()
    api.FactionStanding = function(id)
      if id == 76 then return 4, "Orgrimmar" end
    end
    api.QuestRewardMoney = function(id) return id == 2 and 150 or 0 end
    api.MoneyText = function(copper) return copper .. "c" end
    ns.QuestPins:Refresh()
    expect(drawn[1].lines()).to_equal({
      { "[30] Sharptalon's Claw" },
      { "2000 experience", 0.6, 0.8, 1 },
      { "150c", 1, 1, 1 },
      { "+250 reputation with Orgrimmar", 0.4, 1, 0.4 },
      { "Leads to Quest 6", 1, 0.82, 0 },
    })
    api.QuestTagId = function(id) return id == 2 and 1 or nil end
    ns.QuestPins:Refresh()
    expect(drawn[1].label).to_equal("30+ 2000xp")
    expect(drawn[1].lines()[1]).to_equal({ "[30+] Sharptalon's Claw" })
    api.QuestTagId = function() return nil end
  end)

  it("leaves the experience off with its switch, and hides a gray quest unless gray quests are on", function()
    ns.Features:Set("questXp", false)
    expect(drawn[1].label).to_equal("30")
    ns.Features:Set("questXp", true)
    api.PlayerLevel = function() return 40 end
    ns.QuestPins:Refresh()
    expect(#drawn).to_equal(0)
    ns.Features:Set("questTrivial", true)
    expect(#drawn).to_equal(1)
    ns.Features:Set("questTrivial", false)
    api.PlayerLevel = function() return 30 end
    ns.QuestPins:Refresh()
  end)

  it("draws the quests of the zone the world map shows, and none for the player's own map", function()
    withView(function(view)
      ns.QuestPins:View(1439)
      expect(#view()).to_equal(1)
      expect(view()[1].title).to_equal("Far Quest")
      expect(view()[1].lines()[2]).to_equal({ "Starts from Gold Pickup Schedule (drops from Riverpaw Runt)", 1, 1, 1 })
      ns.QuestPins:View(1438)
      expect(#view()).to_equal(0)
    end)
  end)

  it("names the quest that hands out a start item, and shows its quest only while the item is in the bags", function()
    local itemCount = api.ItemCount
    withView(function(view)
      api.ItemCount = function(id) return id == 6775 and 1 or 0 end
      ns.QuestPins:View(1440)
      expect(#view()).to_equal(1)
      expect(view()[1].lines()[2]).to_equal({ "Starts from Tome of Divinity (reward of The Tome of Divinity)", 1, 1, 1 })
      api.ItemCount = function() return 0 end
      ns.QuestPins:View(1440)
      expect(#view()).to_equal(0)
      expect(
        ns.QuestRules.Why(
          { id = 4, startItem = { id = 6775, name = "Tome of Divinity", rewardOf = { 1641 } } },
          {},
          ns.Facade.Quests:Player()
        )[1]
      ).to_equal({ "item", "needs Tome of Divinity, the reward of quest 1641" })
    end)
    api.ItemCount = itemCount
  end)
end)
