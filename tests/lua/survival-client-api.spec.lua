-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Survival.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi
local hidden = false
ns.TestGlobals.UnitHealth = function() return hidden and "secret-health" or 40 end
ns.TestGlobals.UnitHealthMax = function() return 200 end

describe("ClientApi health for the survival alerts", function()
  it("gives health and maximum when the client has no issecretvalue", function()
    expect({ api.PlayerHealth() }).to_equal({ 40, 200, false })
    expect(api.HealthProbe()).to_equal({ check = false, secret = false, alphaPath = false })
  end)

  it("gives nothing but the secret flag when issecretvalue marks health secret", function()
    ns.TestGlobals.issecretvalue = function(v) return v == "secret-health" end
    hidden = true
    expect({ api.PlayerHealth() }).to_equal({ nil, nil, true })
    hidden = false
    expect({ api.PlayerHealth() }).to_equal({ 40, 200, false })
  end)

  it("offers no alpha path without the curve calls", function() expect(api.HealthAlphaSupported()).to_equal(false) end)

  it("builds one step curve per threshold, 1 below it and 0 from it, and passes it to UnitHealthPercent", function()
    local built = {}
    ns.TestGlobals.Enum = { LuaCurveType = { Step = "step" } }
    ns.TestGlobals.C_CurveUtil = {
      CreateCurve = function()
        local curve = { points = {} }
        function curve:SetType(t) self.type = t end
        function curve:AddPoint(x, y) self.points[#self.points + 1] = { x, y } end
        built[#built + 1] = curve
        return curve
      end,
    }
    ns.TestGlobals.UnitHealthPercent = function(unit, _, curve) return { unit = unit, curve = curve } end
    local first = api.HealthAlpha(0.2)
    local again = api.HealthAlpha(0.2)
    expect(#built).to_equal(1)
    expect(first.unit).to_equal("player")
    expect(again.curve).to_equal(first.curve)
    expect({ first.curve.type, first.curve.points }).to_equal({ "step", { { 0, 1 }, { 0.2, 0 } } })
    expect(api.HealthProbe().alphaPath).to_equal(true)
    expect(api.HealthAlphaSupported()).to_equal(true)
  end)
end)
