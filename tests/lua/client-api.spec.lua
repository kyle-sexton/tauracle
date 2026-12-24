-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi

describe("ClientApi", function()
  it("is one table the area files fill, each adding its own boot step", function()
    expect(type(api.Protect)).to_equal("function")
    expect(type(api.WorldVector)).to_equal("function")
    expect(type(api.AcceptQuest)).to_equal("function")
    expect(type(api.TalentTabs)).to_equal("function")
    expect(type(api.SetBinding)).to_equal("function")
    local steps = table.concat(ns.Boot.steps, ",")
    expect(steps).to_equal(
      "Core\\Boot.lua,Core\\ClientApi\\Base.lua,Core\\ClientApi\\Map.lua,Core\\ClientApi\\Items.lua,"
        .. "Core\\ClientApi\\Quests.lua,Core\\ClientApi\\Spells.lua,Core\\ClientApi\\Settings.lua,"
        .. "Core\\ClientApi\\Automation.lua,Core\\ClientApi\\Frames.lua"
    )
  end)

  it("Global returns an allowlisted global and nil for any other name, game functions included", function()
    ns.TestGlobals.UIParent, TauracleQuestieDB, ns.TestGlobals.GameTooltip =
      { ui = true }, { db = true }, { tip = true }
    ns.TestGlobals.CastSpellByName = function() end
    expect(api.Global("UIParent")).to_equal(UIParent)
    expect(api.Global("GameTooltip")).to_equal(GameTooltip)
    expect(api.Global("TauracleQuestieDB")).to_equal(TauracleQuestieDB)
    TauracleData = { zones = {} }
    expect(api.Global("TauracleData")).to_equal(TauracleData)
    expect(api.Global("CastSpellByName")).to_be_nil()
    expect(api.Global("SLASH_TAUR1")).to_be_nil()
  end)

  it(
    "AddOnMemoryKB refreshes the usage before reading one addon's, and is nil on a client without the calls",
    function()
      expect(api.AddOnMemoryKB("Tauracle_Data")).to_be_nil()
      local fresh = false
      ns.TestGlobals.UpdateAddOnMemoryUsage = function() fresh = true end
      ns.TestGlobals.GetAddOnMemoryUsage = function(name) return fresh and name == "Tauracle_Data" and 57.4 or 0 end
      expect(api.AddOnMemoryKB("Tauracle_Data")).to_equal(57.4)
      ns.TestGlobals.UpdateAddOnMemoryUsage, ns.TestGlobals.GetAddOnMemoryUsage = nil, nil
    end
  )
end)

describe("Item tooltip hook", function()
  it("hands over the item tooltips the player sees, never a hidden scanning tooltip such as Pawn's", function()
    local postCall
    ns.TestGlobals.Enum = { TooltipDataType = { Item = 0 } }
    ns.TestGlobals.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) postCall = fn end }
    local seen = {}
    api.OnItemTooltip(function(tooltip, link) seen[#seen + 1] = tooltip:GetName() .. "=" .. link end)
    local function tip(name)
      return { GetName = function() return name end, GetItem = function() return "Sword", "[Sword]" end }
    end
    postCall(tip("PawnPrivateTooltip1"))
    postCall(tip("GameTooltip"))
    postCall(tip("ItemRefTooltip"))
    expect(seen).to_equal({ "GameTooltip=[Sword]", "ItemRefTooltip=[Sword]" })
    ns.TestGlobals.Enum, ns.TestGlobals.TooltipDataProcessor = nil, nil
  end)
end)

describe("Quest log rewards and abandoning", function()
  local calls
  local function game(modern)
    calls = {}
    local selectedId, selectedIndex = 77, 3
    ns.TestGlobals.C_QuestLog = { GetLogIndexForQuestID = function(id) return id == 5 and 9 or nil end }
    if modern then
      ns.TestGlobals.C_QuestLog.GetSelectedQuest = function() return selectedId end
      ns.TestGlobals.C_QuestLog.SetSelectedQuest = function(id)
        selectedId = id
        calls[#calls + 1] = "select:" .. id
      end
    else
      ns.TestGlobals.C_QuestLog.GetSelectedQuest, ns.TestGlobals.C_QuestLog.SetSelectedQuest = nil, nil
    end
    ns.TestGlobals.GetQuestLogSelection = function() return selectedIndex end
    ns.TestGlobals.SelectQuestLogEntry = function(i)
      selectedIndex = i
      calls[#calls + 1] = "index:" .. i
    end
    ns.TestGlobals.GetNumQuestLogRewards = function() return 1 end
    ns.TestGlobals.GetNumQuestLogChoices = function() return 2 end
    ns.TestGlobals.GetQuestLogItemLink = function(kind, i)
      return not (kind == "choice" and i == 2) and ("[" .. kind .. i .. "]") or nil
    end
    ns.TestGlobals.GetQuestLogRewardMoney = function() return 120 end
    ns.TestGlobals.SetAbandonQuest = function() calls[#calls + 1] = "mark" end
    ns.TestGlobals.AbandonQuest = function() calls[#calls + 1] = "abandon" end
  end

  it("reads the rewards with the quest selected by id, then puts the selection back", function()
    game(true)
    expect(api.QuestLogRewards(5)).to_equal({ links = { "[reward1]", "[choice1]" }, missing = 1, money = 120 })
    expect(calls).to_equal({ "select:5", "select:77" })
  end)

  it("selects by log index on a client without C_QuestLog's selection, and puts the index back", function()
    game(false)
    expect(#api.QuestLogRewards(5).links).to_equal(2)
    expect(calls).to_equal({ "index:9", "index:3" })
  end)

  it("reads nothing for a quest not in the log or a client without the calls", function()
    game(true)
    expect(api.QuestLogRewards(6)).to_be_nil()
    ns.TestGlobals.GetQuestLogItemLink = nil
    expect(api.QuestLogRewards(5)).to_be_nil()
    expect(calls).to_equal({})
  end)

  it(
    "abandons by selecting, marking and abandoning, the bare calls first, and refuses a quest not in the log",
    function()
      game(true)
      expect(api.AbandonQuest(5)).to_equal(true)
      expect(calls).to_equal({ "select:5", "mark", "abandon" })
      calls = {}
      expect(api.AbandonQuest(6)).to_equal(false)
      expect(calls).to_equal({})
      game(false)
      expect(api.AbandonQuest(5)).to_equal(true)
      expect(calls).to_equal({ "index:9", "mark", "abandon" })
    end
  )
end)

describe("ClientApi.ItemMinLevel", function()
  it("reads the level an item requires, and nothing for an item the client has not cached", function()
    local saved = C_Item
    ns.TestGlobals.C_Item = {
      GetItemInfo = function(link)
        if link == "[Chest]" then return "Chest", link, 2, 40, 35 end
      end,
    }
    local known, unknown = api.ItemMinLevel("[Chest]"), api.ItemMinLevel("[Ghost]")
    ns.TestGlobals.C_Item = saved
    expect(known).to_equal(35)
    expect(unknown).to_be_nil()
  end)
end)

describe("ClientApi.BagConsumables", function()
  it("lists each consumable once, food filed under any subclass, with its use spell and tooltip text", function()
    local saved = { C_Container, C_Item, C_TooltipInfo }
    local bag = { 787, 787, 1205, 2589, 118 }
    local info = {
      [787] = { "Slitherskin Mackerel", 5, 0, 0 },
      [1205] = { "Melon Juice", 15, 0, 5 },
      [2589] = { "Linen Cloth", 0, 7, 0 },
      [118] = { "Minor Healing Potion", 1, 0, 1 },
    }
    local spells = { [1205] = "Drink", [118] = "Healing Potion" }
    ns.TestGlobals.C_Container = {
      GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
      GetContainerItemID = function(_, slot) return bag[slot] end,
    }
    ns.TestGlobals.C_Item = {
      GetItemInfo = function(id)
        local i = info[id]
        return i[1], nil, 1, 5, i[2], nil, nil, 20, nil, nil, 1, i[3], i[4]
      end,
      GetItemSpell = function(id) return spells[id] end,
    }
    ns.TestGlobals.C_TooltipInfo = {
      GetHyperlink = function(link)
        if link == "item:787" then
          return {
            lines = { { leftText = "Slitherskin Mackerel" }, { leftText = "Use: Restores 61.2 health over 18 sec." } },
          }
        end
        return { lines = {} }
      end,
    }
    local list = api.BagConsumables()
    ns.TestGlobals.C_Container, ns.TestGlobals.C_Item, ns.TestGlobals.C_TooltipInfo = saved[1], saved[2], saved[3]
    expect(#list).to_equal(3)
    expect(list[1]).to_equal({
      id = 787,
      name = "Slitherskin Mackerel",
      minLevel = 5,
      subclass = 0,
      text = "Slitherskin Mackerel\nUse: Restores 61.2 health over 18 sec.",
    })
    expect(list[2].spell).to_equal("Drink")
    expect(list[2].text).to_be_nil()
    expect(list[3].name).to_equal("Minor Healing Potion")
  end)
end)

describe("ClientApi.BagItems and QuestLogSpecialItems", function()
  it("lists each bag item once with its use spell and the quest the client ties it to", function()
    local saved = { C_Container, C_Item }
    local bag = { 12346, 12346, 10441, 2589 }
    ns.TestGlobals.C_Container = {
      GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
      GetContainerItemID = function(_, slot) return bag[slot] end,
      GetContainerItemQuestInfo = function(_, slot)
        if bag[slot] == 12346 then return { isQuestItem = true, questID = 4763, isActive = true } end
        if bag[slot] == 10441 then return { isQuestItem = true, questID = 6981, isActive = false } end
        return { isQuestItem = false }
      end,
    }
    ns.TestGlobals.C_Item = { GetItemSpell = function(id) return id == 12346 and "Fill Bowl" or nil end }
    local list = api.BagItems()
    ns.TestGlobals.C_Container, ns.TestGlobals.C_Item = saved[1], saved[2]
    expect(list).to_equal({
      { id = 12346, spell = "Fill Bowl", questId = 4763, active = true },
      { id = 10441, questId = 6981, active = false },
      { id = 2589, active = false },
    })
  end)

  it(
    "maps each quest in the log to the log's usable item, a finished quest's only when the log says to show it",
    function()
      local saved = { C_QuestLog, GetQuestLogSpecialItemInfo }
      local rows = {
        { questID = 0, isHeader = true },
        { questID = 881 },
        { questID = 4763 },
        { questID = 900 },
        { questID = 901 },
      }
      local special = {
        [2] = { "|cffffffff|Hitem:10327::::::::|h[Horn]|h|r" },
        [3] = { "|Hitem:12346:0|h[Bowl]|h", nil, nil, false },
        [5] = { "|Hitem:777|h[Done]|h", nil, nil, true },
      }
      ns.TestGlobals.C_QuestLog = {
        GetNumQuestLogEntries = function() return #rows end,
        GetInfo = function(i) return rows[i] end,
        IsComplete = function(id) return id == 4763 or id == 901 end,
      }
      ns.TestGlobals.GetQuestLogSpecialItemInfo = function(i)
        local s = special[i] or {}
        return s[1], s[2], s[3], s[4]
      end
      local map = api.QuestLogSpecialItems()
      ns.TestGlobals.GetQuestLogSpecialItemInfo = nil
      local none = api.QuestLogSpecialItems()
      ns.TestGlobals.C_QuestLog, GetQuestLogSpecialItemInfo = saved[1], saved[2]
      expect(map).to_equal({ [881] = 10327, [901] = 777 })
      expect(none).to_equal({})
    end
  )

  it(
    "names the quests the game's tracker shows: watched (watch type 0 or 1), while the tracker is shown and open",
    function()
      local saved = { C_QuestLog, ObjectiveTrackerFrame }
      local types = { [881] = 0, [4763] = 1 }
      ns.TestGlobals.C_QuestLog = { GetQuestWatchType = function(id) return types[id] end }
      local tracker = { shown = true, collapsed = false }
      ns.TestGlobals.ObjectiveTrackerFrame =
        { IsShown = function() return tracker.shown end, IsCollapsed = function() return tracker.collapsed end }
      local ids = { 881, 4763, 900 }
      local open = api.TrackerQuests(ids)
      tracker.collapsed = true
      local collapsed = api.TrackerQuests(ids)
      tracker.collapsed, tracker.shown = false, false
      local hidden = api.TrackerQuests(ids)
      ns.TestGlobals.ObjectiveTrackerFrame = nil
      local noFrame = api.TrackerQuests(ids)
      ns.TestGlobals.C_QuestLog = {}
      local noApi = api.TrackerQuests(ids)
      ns.TestGlobals.C_QuestLog, ns.TestGlobals.ObjectiveTrackerFrame = saved[1], saved[2]
      expect({ open, collapsed, hidden, noFrame, noApi }).to_equal({
        { [881] = true, [4763] = true },
        {},
        {},
        { [881] = true, [4763] = true },
        {},
      })
    end
  )
end)
