-- loads: addon/Tauracle/Core/Boot.lua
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

local ns = __addon_ns
local inCombat = false
ns.ClientApi.InCombat = function() return inCombat end

describe("CombatQueue", function()
  it("runs a change at once out of combat", function()
    local ran = 0
    ns.CombatQueue:Run(function() ran = ran + 1 end)
    expect(ran).to_equal(1)
  end)

  it("holds changes during combat and runs them in order when combat ends", function()
    local order = {}
    inCombat = true
    ns.CombatQueue:Run(function() order[#order + 1] = "a" end)
    ns.CombatQueue:Run(function() order[#order + 1] = "b" end)
    expect(#order).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(order).to_equal({ "a", "b" })
  end)

  it("does not run a held change twice", function()
    local ran = 0
    inCombat = true
    ns.CombatQueue:Run(function() ran = ran + 1 end)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(ran).to_equal(1)
  end)

  it("runs the changes held after one that fails", function()
    local ran = 0
    inCombat = true
    ns.CombatQueue:Run(function() error("broken change") end)
    ns.CombatQueue:Run(function() ran = ran + 1 end)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(ran).to_equal(1)
  end)
end)
