-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua

local function has(list, value)
  for _, v in ipairs(list) do if v == value then return true end end
  return false
end

describe("Facade", function()
  it("is published as the Tauracle global", function()
    expect(type(Tauracle)).to_equal("table")
    expect(Tauracle).to_equal(__addon_ns.Facade)
  end)

  it("registers a slice under its name and returns it", function()
    local slice = {}
    expect(Tauracle:Register("Quests", slice)).to_equal(slice)
    expect(Tauracle.Quests).to_equal(slice)
  end)

  it("refuses to register one name twice", function()
    Tauracle:Register("Gear", {})
    expect(pcall(Tauracle.Register, Tauracle, "Gear", {})).to_equal(false)
  end)

  it("lists in the boot trace each vendored or generated table whose file did not load", function()
    local steps = __addon_ns.Boot.steps
    expect(has(steps, "missing:GatherNodes")).to_equal(true)
    expect(has(steps, "missing:GeneratedPlan")).to_equal(true)
    expect(steps[#steps]).to_equal("Core\\Facade.lua")
  end)
end)
