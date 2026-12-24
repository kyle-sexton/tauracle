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
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi

describe("Protect", function()
  it("returns the handler's result when it does not fail", function()
    expect(api.Protect("ok", function(a, b) return a + b end)(2, 3)).to_equal(5)
    expect(api.ErrorCount()).to_equal(0)
  end)

  it("catches a failing handler, counts it, and reports the place and message once", function()
    local reported = {}
    api.OnError = function(where, message) reported[#reported + 1] = where .. ": " .. message end
    local bad = api.Protect("tooltip", function() error("boom", 0) end)
    expect(bad()).to_be_nil()
    bad()
    expect(api.ErrorCount()).to_equal(2)
    expect(#reported).to_equal(1)
    expect(reported[1]).to_equal("tooltip: boom")
  end)

  it("keeps one failing event handler from stopping the others", function()
    local ran = false
    ns.Events:On("TEST_EVENT", function() error("first fails", 0) end)
    ns.Events:On("TEST_EVENT", function() ran = true end)
    ns.Events:Dispatch("TEST_EVENT")
    expect(ran).to_equal(true)
  end)
end)

describe("Secret values", function()
  it("drops secret item stats instead of passing them on", function()
    ns.TestGlobals.issecretvalue = function(v) return v == "SECRET" end
    ns.TestGlobals.C_Item =
      { GetItemStats = function() return { ITEM_MOD_STAMINA_SHORT = 5, ITEM_MOD_AGILITY_SHORT = "SECRET" } end }
    expect(api.ItemStats("[Item]")).to_equal({ ITEM_MOD_STAMINA_SHORT = 5 })
    ns.TestGlobals.issecretvalue = nil
  end)
end)
