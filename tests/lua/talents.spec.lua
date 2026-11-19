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
-- loads: addon/Tauracle/Features/Talents/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
local ranks = { Ferocity = 1 }
api.TalentRanks = function() return ranks end
local unspent = 1
api.UnspentTalentPoints = function() return unspent end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }

ns.Plan:Use({ sourcePriority = {}, talentBuild = {
  { level = 10, talent = "Ferocity", tree = "Feral Combat", rank = 1 },
  { level = 11, talent = "Ferocity", tree = "Feral Combat", rank = 2 },
  { level = 12, talent = "Feral Instinct", tree = "Feral Combat", rank = 1 },
} })

TauracleJournal = nil
ns.Journal:Init()

describe("Talents service", function()
  it("names the first plan step not yet spent as the next point", function()
    local nextStep = Tauracle.Talents:Next()
    expect(nextStep.talent).to_equal("Ferocity")
    expect(nextStep.rank).to_equal(2)
    expect(nextStep.index).to_equal(2)
  end)

  it("moves on once that point is spent", function()
    ranks.Ferocity = 2
    expect(Tauracle.Talents:Next().talent).to_equal("Feral Instinct")
  end)

  it("has no next point when the plan is fully spent", function()
    ranks["Feral Instinct"] = 1
    expect(Tauracle.Talents:Next()).to_be_nil()
    ranks.Ferocity, ranks["Feral Instinct"] = 1, nil
  end)

  it("tells the player where to spend an unspent point and records it", function()
    printed = {}
    Tauracle.Talents:Notify()
    expect(printed[1]).to_equal("Tauracle: next talent point: Ferocity 2 (Feral Combat)")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("talent-next")
    expect(last.data.talent).to_equal("Ferocity")
  end)

  it("says nothing with no unspent point", function()
    printed, unspent = {}, 0
    Tauracle.Talents:Notify()
    expect(#printed).to_equal(0)
    unspent = 1
  end)

  it("lists the plan with the next step marked, for the talent panel", function()
    local lines = Tauracle.Talents:PlanLines(3)
    expect(lines[1]).to_equal("  10 Ferocity 1 (Feral Combat)")
    expect(lines[2]).to_equal("> 11 Ferocity 2 (Feral Combat)")
    expect(#lines).to_equal(3)
  end)
end)
