-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua

local ns = __addon_ns
local tauren = {
  class = "DRUID",
  race = "Tauren",
  faction = "Horde",
  level = 12,
  game = "FOREVER",
  gender = "MALE",
  locale = "enUS",
}
local applies = function(text, ctx) return ns.RouteFilter.Applies(text, ctx or tauren) end

describe("Route filter, edge cases", function()
  it("matches a filter of only spaces", function() expect(applies("   ")).to_equal(true) end)

  it("matches class, game and gender in any case, but race and faction only as written", function()
    expect(applies("druid")).to_equal(true)
    expect(applies("DRUID")).to_equal(true)
    expect(applies("forever")).to_equal(true)
    expect(applies("male")).to_equal(true)
    expect(applies("tauren")).to_equal(false)
    expect(applies("horde")).to_equal(false)
  end)

  it("reads a number as reached at exactly that level, and a missing level as 1", function()
    expect(applies("12")).to_equal(true)
    expect(applies("13")).to_equal(false)
    expect(applies("10 !13")).to_equal(true)
    local noLevel = { class = "DRUID", race = "Tauren", faction = "Horde", game = "FOREVER" }
    expect(applies("1", noLevel)).to_equal(true)
    expect(applies("2", noLevel)).to_equal(false)
  end)

  it("matches Undead only for the Scourge race, and Scourge itself too", function()
    local undead = { class = "MAGE", race = "Scourge", faction = "Horde", level = 1, game = "FOREVER" }
    expect(applies("Scourge", undead)).to_equal(true)
    expect(applies("Undead")).to_equal(false)
  end)

  it("matches the locale as written, and never when the context has none", function()
    expect(applies("enUS")).to_equal(true)
    expect(applies("enGB")).to_equal(false)
    expect(applies("enUS", { class = "DRUID", race = "Tauren", faction = "Horde", level = 12, game = "FOREVER" })).to_equal(
      false
    )
  end)

  it(
    "never matches gender when the context has none",
    function()
      expect(applies("Male", { class = "DRUID", race = "Tauren", faction = "Horde", level = 12, game = "FOREVER" })).to_equal(
        false
      )
    end
  )

  it("never matches a word that names nothing about the character", function()
    expect(applies("skip")).to_equal(false)
    expect(applies("None")).to_equal(false)
  end)

  it("reads commas as word breaks and ignores spaces around / and inside parentheses", function()
    expect(applies("Tauren,Druid")).to_equal(true)
    expect(applies("Tauren,Orc")).to_equal(false)
    expect(applies("Orc / Tauren")).to_equal(true)
    expect(applies("( Orc/Tauren ) Druid")).to_equal(true)
  end)

  it("combines several groups and groups inside alternatives", function()
    expect(applies("(Orc/Tauren) (Druid/Shaman)")).to_equal(true)
    expect(applies("(Orc/Troll) (Druid/Shaman)")).to_equal(false)
    expect(applies("Orc/(Tauren Druid)")).to_equal(true)
    expect(applies("Orc/!(Tauren Druid)")).to_equal(false)
    expect(applies("Horde !Druid/12")).to_equal(true)
    expect(applies("Horde !Druid/13")).to_equal(false)
  end)
end)
