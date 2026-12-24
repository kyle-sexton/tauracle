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
-- loads: addon/Tauracle/Features/Settings/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
local inCombat = false
api.InCombat = function() return inCombat end
local cvars = { nameplateShowEnemies = "0" }
local writes = 0
api.GetCVar = function(name) return cvars[name] end
api.SetCVar = function(name, value)
  cvars[name] = value
  writes = writes + 1
end

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.Plan:Use({ sourcePriority = {}, cvars = { nameplateShowEnemies = "1" }, researchAsOf = "2026-11-18" })

describe("Settings", function()
  it("applies the plan's game settings once and records what changed", function()
    Tauracle.Settings:ApplyPlan()
    expect(cvars.nameplateShowEnemies).to_equal("1")
    Tauracle.Settings:ApplyPlan()
    expect(writes).to_equal(1)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("settings")
    expect(last.data.changed).to_equal(1)
  end)

  it("skips a setting that already has the value", function()
    writes = 0
    Tauracle.Settings:Apply({ nameplateShowEnemies = "1" }, "test")
    expect(writes).to_equal(0)
  end)

  it("waits for combat to end before changing anything", function()
    writes, inCombat = 0, true
    Tauracle.Settings:Apply({ nameplateShowEnemies = "0" }, "test")
    expect(writes).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(cvars.nameplateShowEnemies).to_equal("0")
  end)
end)
