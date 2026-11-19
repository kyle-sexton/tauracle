-- loads: addon/Tauracle/Core/Facade.lua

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
end)
