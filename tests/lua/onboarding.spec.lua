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
-- loads: addon/Tauracle/Features/Onboarding/Service.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
local classId = 11
api.PlayerClassId = function() return classId end
api.PlayerClass = function() return classId == 11 and "DRUID" or "WARRIOR" end
api.PlayerClassName = function() return classId == 11 and "Druid" or "Warrior" end
local tabs = {}
local function points(a, b, c)
  tabs = {
    { name = "Balance", points = a, raw = "r1" },
    { name = "Feral Combat", points = b, raw = "r2" },
    { name = "Restoration", points = c, raw = "r3" },
  }
end
local realTalentTabs = api.TalentTabs
api.TalentTabs = function() return tabs end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }

ns.GeneratedPlan = {
  plans = {},
  defaults = { [1] = 3, [11] = 2 },
  specs = {
    [1] = {
      [1] = { name = "Arms", tab = 1, primaryForTab = true },
      [2] = { name = "Fury", tab = 2, primaryForTab = true },
      [3] = { name = "Protection", tab = 3, primaryForTab = true },
    },
    [11] = {
      [1] = { name = "Balance", tab = 1, primaryForTab = true },
      [2] = { name = "Feral (Damage)", tab = 2, primaryForTab = true },
      [3] = { name = "Feral (Tank)", tab = 2, primaryForTab = false },
      [4] = { name = "Restoration", tab = 3, primaryForTab = true },
    },
  },
}

local shown
ns.Wizard = {
  Show = function(_, model, flow, onFinish)
    shown = {
      model = model,
      confirm = function(spec, goal)
        flow:SetSpec(spec)
        flow:SetGoal(goal)
        flow:SetKeep(true)
        onFinish(flow:Result())
      end,
    }
  end,
}

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
local O = Tauracle.Onboarding
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end

describe("Spec preselection (D10)", function()
  it("gives the leveling spec before any point is spent", function()
    expect(O.Preselect(11, { 0, 0, 0 })).to_equal(2)
    expect(O.Preselect(1, { 0, 0, 0 })).to_equal(3)
  end)

  it("gives the primaryForTab spec of the tab with the most points", function()
    expect(O.Preselect(11, { 0, 14, 0 })).to_equal(2)
    expect(O.Preselect(11, { 0, 3, 10 })).to_equal(4)
    expect(O.Preselect(1, { 7, 2, 0 })).to_equal(1)
  end)

  it("gives the leveling spec on a tie", function() expect(O.Preselect(1, { 5, 5, 0 })).to_equal(3) end)

  it("lists the class's specs in id order", function()
    local specs = O.Specs(11)
    expect(#specs).to_equal(4)
    expect(specs[3]).to_equal({ label = "Feral (Tank)", value = 3 })
  end)
end)

describe("Wizard", function()
  it("opens at login while the wizard is not done, with the class, tabs and preselected spec", function()
    points(0, 14, 0)
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    expect(shown.model.className).to_equal("Druid")
    expect(shown.model.preselect).to_equal(2)
    expect(shown.model.mode).to_equal("fast")
    expect(#shown.model.specs).to_equal(4)
  end)

  it("saves the choice per the CharacterChoice contract and journals it", function()
    shown.confirm(3, "safe")
    expect(TauracleCharacter.schema).to_equal(1)
    expect(TauracleCharacter.spec).to_equal(3)
    expect(TauracleCharacter.mode).to_equal("fast")
    expect(TauracleCharacter.safe).to_equal(true)
    expect(TauracleCharacter.wizardDone).to_equal(true)
    expect(ns.Plan:Safe()).to_equal(true)
    local entry = last()
    expect(entry.kind).to_equal("wizard")
    expect(entry.data.class).to_equal("DRUID")
    expect(entry.data.tab2).to_equal("Feral Combat:14")
    expect(entry.data.preselect).to_equal(2)
    expect(entry.data.preselectName).to_equal("Feral (Damage)")
    expect(entry.data.spec).to_equal(3)
    expect(entry.data.mode).to_equal("safe")
  end)

  it("stores complete as its own mode and fast as fast without safe", function()
    shown.confirm(2, "complete")
    expect(TauracleCharacter.mode).to_equal("complete")
    expect(TauracleCharacter.safe).to_equal(false)
    shown.confirm(2, "fast")
    expect(ns.Plan:Mode()).to_equal("fast")
    expect(ns.Plan:Safe()).to_equal(false)
  end)

  it("tells every slice to redraw after the choice is saved", function()
    local redrawn = 0
    ns.Features:OnChange("routeLine", function() redrawn = redrawn + 1 end)
    shown.confirm(2, "fast")
    expect(redrawn).to_equal(1)
  end)

  it("stays closed at login once the wizard is done", function()
    shown = nil
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect(shown).to_be_nil()
  end)
end)

describe("Respec notice (C18)", function()
  it("offers the wizard once when the talent points point to another tab than the saved spec's", function()
    TauracleCharacter.spec = 4
    points(0, 12, 2)
    printed = {}
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    expect(#printed).to_equal(1)
    expect(printed[1]).to_equal(
      "Tauracle: your talent points now point to Feral (Damage), not Restoration. /taur setup to choose again."
    )
    expect(last().kind).to_equal("spec-notice")
    ns.Events:Dispatch("PLAYER_TALENT_UPDATE")
    expect(#printed).to_equal(1)
  end)

  it("says nothing for a spec that shares the tab the points are in", function()
    TauracleCharacter.spec = 3
    O.noticed = nil
    printed = {}
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    expect(#printed).to_equal(0)
  end)
end)

describe("Talent tabs from the game", function()
  it("reads name and points in both return shapes and keeps the raw returns", function()
    ns.TestGlobals.GetNumTalentTabs = function() return 2 end
    ns.TestGlobals.GetTalentTabInfo = function(tab)
      if tab == 1 then return 283, "Balance", "Spells of nature", 136096, 5 end
      return "Feral Combat", 132276, 9, "DruidFeralCombat"
    end
    local read = realTalentTabs()
    expect(read[1].name).to_equal("Balance")
    expect(read[1].points).to_equal(5)
    expect(read[1].raw).to_equal("283|Balance|string|136096|5")
    expect(read[2].name).to_equal("Feral Combat")
    expect(read[2].points).to_equal(9)
  end)

  it(
    "reads Forever's trait tree: tabs in group order with points spent, unspent points, and ranks by talent name",
    function()
      local savedNum = GetNumTalentTabs
      ns.TestGlobals.GetNumTalentTabs = nil
      ns.TestGlobals.C_ClassTalents = { GetActiveConfigID = function() return 7 end }
      ns.TestGlobals.C_Traits = {
        GetConfigInfo = function(id) return id == 7 and { treeIDs = { 9 } } or nil end,
        GetGroupDisplayInfoByTreeID = function()
          return {
            { groupID = 11347, displayName = "Feral Combat", orderIndex = 1 },
            { groupID = 11346, displayName = "Balance", orderIndex = 0 },
            { groupID = 11348, displayName = "Restoration", orderIndex = 2 },
          }
        end,
        GetGroupCurrencyInfo = function(_, ids)
          return { { currencyInfos = { { spent = ({ [11347] = 14, [11346] = 0, [11348] = 0 })[ids[1]] } } } }
        end,
        GetTreeCurrencyInfo = function() return { { quantity = 2 } } end,
        GetTreeNodes = function() return { 101, 102 } end,
        GetNodeInfo = function(_, node)
          if node == 101 then return { isVisible = true, entryIDs = { 501 }, currentRank = 3 } end
          return { isVisible = true, entryIDs = { 502 }, currentRank = 0 }
        end,
        GetEntryInfo = function(_, entry) return { definitionID = entry + 100 } end,
        GetDefinitionInfo = function(def) return { spellID = def } end,
      }
      local savedSpell = C_Spell
      ns.TestGlobals.C_Spell =
        { GetSpellInfo = function(id) return { name = ({ [601] = "Ferocity", [602] = "Feral Instinct" })[id] } end }
      local read = realTalentTabs()
      expect(#read).to_equal(3)
      expect(read[1].name).to_equal("Balance")
      expect(read[2].name).to_equal("Feral Combat")
      expect(read[2].points).to_equal(14)
      expect(api.UnspentTalentPoints()).to_equal(2)
      expect(api.TalentRanks()).to_equal({ Ferocity = 3, ["Feral Instinct"] = 0 })
      ns.TestGlobals.C_ClassTalents, ns.TestGlobals.C_Traits, ns.TestGlobals.C_Spell, ns.TestGlobals.GetNumTalentTabs =
        nil, nil, savedSpell, savedNum
    end
  )

  it(
    "counts unspent points as level - 9 minus the points in the tabs when the client has no unspent-points API",
    function()
      ns.TestGlobals.GetUnspentTalentPoints, ns.TestGlobals.UnitCharacterPoints = nil, nil
      ns.TestGlobals.UnitLevel = function() return 25 end
      expect(api.UnspentTalentPoints()).to_equal(2)
      ns.TestGlobals.UnitLevel = function() return 5 end
      expect(api.UnspentTalentPoints()).to_equal(0)
    end
  )
end)
