-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua

local ns = __addon_ns
local tauren = { class = "DRUID", race = "Tauren", faction = "Horde", level = 12, game = "FOREVER", gender = "MALE" }
local applies = function(text, ctx) return ns.RouteFilter.Applies(text, ctx or tauren) end

describe("Route filter (RestedXP << tokens)", function()
  it("matches an empty filter", function()
    expect(applies(nil)).to_equal(true)
    expect(applies("")).to_equal(true)
  end)

  it("matches class, race and faction case as RestedXP writes them", function()
    expect(applies("Druid")).to_equal(true)
    expect(applies("Tauren Druid")).to_equal(true)
    expect(applies("Horde")).to_equal(true)
    expect(applies("Orc")).to_equal(false)
    expect(applies("Alliance")).to_equal(false)
  end)

  it("treats / as or, spaces as and, and ! as not", function()
    expect(applies("Orc/Troll")).to_equal(false)
    expect(applies("Orc/Tauren")).to_equal(true)
    expect(applies("Horde Warrior/Horde Shaman")).to_equal(false)
    expect(applies("!Tauren")).to_equal(false)
    expect(applies("!Orc !Troll")).to_equal(true)
  end)

  it("reads a number as a minimum level", function()
    expect(applies("10")).to_equal(true)
    expect(applies("!13")).to_equal(true)
    expect(applies("20")).to_equal(false)
  end)

  it("knows the game is Forever, so tbc and wotlk steps drop out", function()
    expect(applies("tbc")).to_equal(false)
    expect(applies("Forever")).to_equal(true)
  end)

  it(
    "reads Undead as Scourge, the game's race name",
    function()
      expect(applies("Undead", { class = "MAGE", race = "Scourge", faction = "Horde", level = 1, game = "FOREVER" })).to_equal(
        true
      )
    end
  )

  it("evaluates parentheses, negated or not", function()
    expect(applies("(Orc/Tauren) Druid")).to_equal(true)
    expect(applies("!(Orc/Troll) Druid")).to_equal(true)
    expect(applies("!(Tauren) Druid")).to_equal(false)
  end)

  it("matches gender words", function()
    expect(applies("Male")).to_equal(true)
    expect(applies("Female")).to_equal(false)
  end)
end)
