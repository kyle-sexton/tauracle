-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Travel.lua
-- loads: addon/Tauracle/Core/ClientApi/Combat.lua
-- loads: addon/Tauracle/Core/ClientApi/Survival.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi

local function guid(npcId) return "Creature-0-1-1-1-" .. npcId .. "-0000000001" end

describe("ClientApi map parents and vectors", function()
  it("climbs to the zone or continent above a map, and stops at a map above the wanted type", function()
    local maps = {
      [1] = { mapID = 1, mapType = 1, parentMapID = 0 },
      [10] = { mapID = 10, mapType = 2, parentMapID = 1 },
      [100] = { mapID = 100, mapType = 3, parentMapID = 10 },
      [1000] = { mapID = 1000, mapType = 5, parentMapID = 100 },
    }
    ns.TestGlobals.C_Map = { GetMapInfo = function(id) return maps[id] end }
    expect({ api.MapZone(1000), api.MapZone(100), api.MapContinent(1000), api.MapContinent(10) }).to_equal({
      100,
      100,
      10,
      10,
    })
    expect(api.MapZone(10)).to_be_nil()
    expect(api.MapContinent(1)).to_be_nil()
    expect(api.MapZone(nil)).to_be_nil()
    expect(api.MapZone(77)).to_be_nil()
  end)

  it("points from the player at a map point, and not on another instance, off the map or without a facing", function()
    local facing, player = 1, { 5, 6, 1 }
    local hbd = {
      GetWorldCoordinatesFromZone = function(_, x, y, map)
        if map == 1412 then return x * 100, y * 100, 1 end
      end,
      GetPlayerWorldPosition = function() return player[1], player[2], player[3] end,
      GetWorldVector = function(_, _, px, py, x, y) return 3, (x - px) + (y - py) end,
    }
    ns.TestGlobals.LibStub = function(name) return name == "HereBeDragonsTauracle-2.0" and hbd or nil end
    ns.TestGlobals.GetPlayerFacing = function() return facing end
    expect({ api.WorldVector(1412, 0.5, 0.25) }).to_equal({ 2, 64 })
    expect({ api.WorldVectorAt(1, 50, 25) }).to_equal({ 2, 64 })
    expect(api.WorldVector(9, 0.5, 0.25)).to_be_nil()
    player = { 5, 6, 0 }
    expect(api.WorldVector(1412, 0.5, 0.25)).to_be_nil()
    player = {}
    expect(api.WorldVector(1412, 0.5, 0.25)).to_be_nil()
    player, facing = { 5, 6, 1 }, nil
    expect(api.WorldVector(1412, 0.5, 0.25)).to_be_nil()
    ns.TestGlobals.LibStub = nil
    expect(api.WorldVector(1412, 0.5, 0.25)).to_be_nil()
  end)
end)

describe("ClientApi nameplates", function()
  it("reads each plate's unit by its token or its unit frame, leaving out one with neither", function()
    ns.TestGlobals.C_NamePlate = {
      GetNamePlates = function()
        return { { namePlateUnitToken = "nameplate1" }, {}, { UnitFrame = { unit = "nameplate2" } } }
      end,
    }
    local ids = { nameplate1 = 3035, nameplate2 = 5785 }
    ns.TestGlobals.UnitGUID = function(unit) return ids[unit] and guid(ids[unit]) end
    ns.TestGlobals.UnitName = function(unit) return ids[unit] and "Mob " .. ids[unit] end
    ns.TestGlobals.UnitExists = function(unit) return ids[unit] ~= nil end
    ns.TestGlobals.UnitLevel, ns.TestGlobals.UnitClassification =
      function() return 9 end, function() return "normal" end
    expect(api.NameplateNpcIds()).to_equal({ 3035, 5785 })
    expect(api.UnitInSight("Mob 5785")).to_equal("nameplate")
    expect(api.UnitInSight("Mob 1")).to_be_nil()
    local seen = api.VisibleUnits()
    expect({ #seen, seen[1].npcId, seen[2].npcId }).to_equal({ 2, 3035, 5785 })
    ns.TestGlobals.C_NamePlate.GetNamePlateForUnit = function(unit) return { plate = unit } end
    expect({ api.NameplateFor("nameplate2") }).to_equal({ { plate = "nameplate2" }, 5785 })
    expect(api.NameplateFor("party1")).to_be_nil()
    ns.TestGlobals.C_NamePlate = nil
    expect(api.NameplateNpcIds()).to_equal({})
  end)

  it("answers no npc id for a secret GUID, and says health or mana is secret", function()
    ns.TestGlobals.UnitGUID = function() return guid(3035) end
    ns.TestGlobals.UnitHealth, ns.TestGlobals.UnitHealthMax = function() return 40 end, function() return 100 end
    ns.TestGlobals.UnitPower, ns.TestGlobals.UnitPowerMax = function() return 7 end, function() return 70 end
    expect(api.UnitNpcId("target")).to_equal(3035)
    expect({ api.PlayerHealth() }).to_equal({ 40, 100, false })
    expect({ api.PlayerMana() }).to_equal({ 7, 70, false })
    ns.TestGlobals.issecretvalue = function(value) return value == guid(3035) or value == 100 or value == 7 end
    local id, health, mana =
      api.UnitNpcId("target"),
      { select("#", api.PlayerHealth()), (select(3, api.PlayerHealth())) },
      (select(3, api.PlayerMana()))
    ns.TestGlobals.issecretvalue = nil
    expect(id).to_be_nil()
    expect(health).to_equal({ 3, true })
    expect(mana).to_equal(true)
  end)

  it("CombatLogEvent hands over every value, nils and all", function()
    ns.TestGlobals.CombatLogGetCurrentEventInfo = function() return 5, nil, "SPELL_DAMAGE", nil end
    expect(select("#", api.CombatLogEvent())).to_equal(4)
    expect((select(3, api.CombatLogEvent()))).to_equal("SPELL_DAMAGE")
    ns.TestGlobals.CombatLogGetCurrentEventInfo = nil
    expect(api.CombatLogEvent()).to_be_nil()
  end)
end)

describe("ClientApi tooltips", function()
  it("shows an item, a spell or text beside the owner, and leaves a forbidden tooltip alone", function()
    local calls, forbidden = {}, false
    ns.TestGlobals.GameTooltip = setmetatable({ IsForbidden = function() return forbidden end }, {
      __index = function(_, method)
        return function(_, value) calls[#calls + 1] = method .. ":" .. tostring(value) end
      end,
    })
    api.ShowItemTooltip("bar", 787, { "a", "b" })
    api.ShowSpellTooltip("bar", 1126)
    api.ShowTextTooltip("bar", { "title", "line" })
    api.ShowTextTooltip("bar", {})
    api.TooltipLine("flight")
    api.HideTooltip()
    expect(calls).to_equal({
      "SetOwner:bar",
      "SetItemByID:787",
      "AddLine:a",
      "AddLine:b",
      "Show:nil",
      "SetOwner:bar",
      "SetSpellByID:1126",
      "Show:nil",
      "SetOwner:bar",
      "SetText:title",
      "AddLine:line",
      "Show:nil",
      "AddLine:flight",
      "Show:nil",
      "Hide:nil",
    })
    calls, forbidden = {}, true
    api.ShowItemTooltip("bar", 787, { "a" })
    api.ShowSpellTooltip("bar", 1126)
    api.ShowTextTooltip("bar", { "title" })
    api.TooltipLine("flight")
    api.HideTooltip()
    ns.TestGlobals.GameTooltip = nil
    api.ShowItemTooltip("bar", 787)
    api.HideTooltip()
    expect(calls).to_equal({})
  end)
end)

describe("ClientApi talents, macros and bags", function()
  it("reads the visible, named talents and finds one to stage", function()
    local nodes = {
      [1] = { isVisible = true, entryIDs = { 11 }, currentRank = 2, maxRanks = 5, canPurchaseRank = true },
      [2] = { isVisible = false, entryIDs = { 12 }, currentRank = 1 },
      [3] = { isVisible = true, entryIDs = {} },
      [4] = { isVisible = true, entryIDs = { 14 }, currentRank = 0, maxRanks = 1 },
    }
    ns.TestGlobals.C_ClassTalents = { GetActiveConfigID = function() return 7 end }
    ns.TestGlobals.C_Traits = {
      GetConfigInfo = function() return { treeIDs = { 70 } } end,
      GetTreeNodes = function() return { 1, 2, 3, 4 } end,
      GetNodeInfo = function(_, node) return nodes[node] end,
      GetEntryInfo = function(_, entry) return { definitionID = entry } end,
      GetDefinitionInfo = function(def) return { overrideName = "Talent " .. def } end,
    }
    expect(api.TalentRanks()).to_equal({ ["Talent 11"] = 2, ["Talent 14"] = 0 })
    expect(api.TalentNode("Talent 14")).to_equal({
      configId = 7,
      nodeId = 4,
      rank = 0,
      maxRanks = 1,
      canPurchase = false,
    })
    expect(api.TalentNode("Talent 12")).to_be_nil()
    ns.TestGlobals.C_ClassTalents, ns.TestGlobals.C_Traits = nil, nil
    expect(api.TalentNode("Talent 11")).to_be_nil()
  end)

  it("edits, renames and deletes only a macro that exists, and renames onto no taken name", function()
    local names, calls = { TAUR_A = 121, TAUR_B = 122 }, {}
    ns.TestGlobals.InCombatLockdown = function() return false end
    ns.TestGlobals.GetMacroIndexByName = function(name) return names[name] or 0 end
    ns.TestGlobals.GetMacroInfo = function() return "TAUR_A", nil, "/say hi" end
    ns.TestGlobals.EditMacro = function(index, name)
      calls[#calls + 1] = index
      if name then names[name] = index end
    end
    ns.TestGlobals.DeleteMacro = function(index) calls[#calls + 1] = -index end
    expect({
      api.EditMacro("None", "x"),
      api.RenameMacro("None", "TAUR_C"),
      api.RenameMacro("TAUR_A", "TAUR_B"),
      api.DeleteMacro("None"),
    }).to_equal({ false, false, false, false })
    expect(calls).to_equal({})
    expect({ api.EditMacro("TAUR_A", "x"), api.RenameMacro("TAUR_A", "TAUR_C"), api.DeleteMacro("TAUR_B") }).to_equal({
      true,
      true,
      true,
    })
    expect(calls).to_equal({ 121, 121, -122 })
  end)

  it("places a macro only on an empty slot with an empty cursor", function()
    local slots, cursor = { [1] = true }, nil
    ns.TestGlobals.HasAction = function(slot) return slots[slot] == true end
    ns.TestGlobals.GetCursorInfo = function() return cursor end
    ns.TestGlobals.PickupMacro, ns.TestGlobals.PlaceAction, ns.TestGlobals.ClearCursor =
      function() end, function(slot) slots[slot] = true end, function() end
    expect(api.PlaceMacro("TAUR_A", 1)).to_equal(false)
    cursor = "item"
    expect(api.PlaceMacro("TAUR_A", 2)).to_equal(false)
    cursor = nil
    expect(api.PlaceMacro("TAUR_A", 2)).to_equal(true)
  end)

  it("walks every bag for links, junk and stack counts, and names an item's use spell without C_Item's", function()
    local bags = { [0] = { 787, 787 }, [4] = { 1205 } }
    ns.TestGlobals.C_Container = {
      GetContainerNumSlots = function(bag) return bags[bag] and #bags[bag] or 0 end,
      GetContainerItemLink = function(bag, slot) return "[" .. bags[bag][slot] .. "]" end,
      GetContainerItemInfo = function(bag, slot) return { itemID = bags[bag][slot], stackCount = 3, quality = bag } end,
    }
    expect(api.BagLinks()).to_equal({ "[787]", "[787]", "[1205]" })
    expect(api.JunkCount()).to_equal(2)
    expect(api.BagItemCounts()).to_equal({ [787] = 6, [1205] = 3 })
    ns.TestGlobals.C_Item = { GetItemInfo = function() return "Melon Juice" end }
    ns.TestGlobals.GetActionInfo = function() return "item", 1205 end
    ns.TestGlobals.GetItemSpell = function() return "Drink" end
    expect(api.ActionAt(1)).to_equal({ kind = "item", id = 1205, name = "Melon Juice", spell = "Drink" })
    ns.TestGlobals.GetItemSpell = nil
    expect(api.ActionAt(1)).to_equal({ kind = "item", id = 1205, name = "Melon Juice" })
  end)
end)

describe("ClientApi quest log ids and objectives", function()
  it("counts the log and reads ids and objectives from either client shape", function()
    local rows = { { "Mulgore", true, 0 }, { "Poison Water", false, 748 } }
    ns.TestGlobals.C_QuestLog = {
      GetNumQuestLogEntries = function() return 2 end,
      GetInfo = function(i) return { title = rows[i][1], isHeader = rows[i][2], questID = rows[i][3] } end,
      GetQuestObjectives = function(id)
        return id == 748
            and {
              { text = "Paws: 2/6", numFulfilled = 2, numRequired = 6, finished = false, type = "item" },
              { finished = true },
            }
          or nil
      end,
    }
    expect(api.QuestLogIds()).to_equal({ 748 })
    expect({ api.QuestObjectiveProgress(748, 1) }).to_equal({ "Paws: 2/6", 2, 6 })
    expect({
      api.QuestObjectiveDone(748, 1),
      api.QuestObjectiveDone(748, 2),
      api.QuestObjectiveDone(748, 3),
      api.QuestObjectiveDone(1, 1),
    }).to_equal({ false, true, false, false })
    expect({ #api.QuestObjectives(748), #api.QuestObjectives(1) }).to_equal({ 2, 0 })
    ns.TestGlobals.C_QuestLog = {}
    ns.TestGlobals.GetNumQuestLogEntries = function() return 2 end
    ns.TestGlobals.GetQuestLogTitle = function(i) return rows[i][1], 5, nil, rows[i][2], false, nil, nil, rows[i][3] end
    expect(api.QuestLogIds()).to_equal({ 748 })
    expect(api.QuestObjectiveDone(748, 1)).to_equal(false)
    expect(api.QuestObjectives(748)).to_equal({})
  end)
end)
