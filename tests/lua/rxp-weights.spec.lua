-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Sources/RestedXP/Weights.lua

local ns = __addon_ns
local api = ns.ClientApi
ns.RXPStatWeights = {
  {
    class = "DRUID",
    spec = "Balance",
    kind = "Speedrun",
    min = 10,
    max = 19,
    title = "Druid Speedrun 10-19",
    weights = { STAT_SPELLDAMAGE = 2 },
  },
  {
    class = "DRUID",
    spec = "Feral Combat",
    kind = "Speedrun",
    min = 10,
    max = 19,
    title = "Druid Speedrun 10-19",
    weights = { ITEM_MOD_STRENGTH_SHORT = 2, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 },
  },
  {
    class = "DRUID",
    spec = "Feral Combat",
    kind = "Speedrun",
    min = 20,
    max = 29,
    title = "Druid Speedrun 20-29",
    weights = { ITEM_MOD_STRENGTH_SHORT = 3 },
  },
  {
    class = "DRUID",
    spec = "Feral Combat",
    kind = "Hardcore",
    min = 10,
    max = 19,
    title = "Druid Hardcore 10-19",
    weights = { ITEM_MOD_STAMINA_SHORT = 4 },
  },
  {
    class = "HUNTER",
    kind = "Speedrun",
    min = 10,
    max = 19,
    title = "Hunter Speedrun 10-19",
    weights = {
      ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1,
      ITEM_MOD_DAMAGE_PER_SECOND_SHORT_RANGED = 5,
      ITEM_MOD_CR_SPEED_SHORT_RANGED = 2,
    },
  },
  {
    class = "WARRIOR",
    spec = "Arms/Fury",
    kind = "Speedrun",
    min = 10,
    max = 19,
    title = "Warrior 10-19",
    weights = { ITEM_MOD_STRENGTH_SHORT = 2 },
  },
  {
    class = "WARRIOR",
    spec = "Protection",
    kind = "Speedrun",
    min = 10,
    max = 19,
    title = "Warrior 10-19",
    weights = { ITEM_MOD_STAMINA_SHORT = 2 },
  },
}
local class, level = "DRUID", 15
api.PlayerClass = function() return class end
api.PlayerLevel = function() return level end
TauracleCharacter = nil
local function useScale(classId, spec, name) ns.Plan:Use({ scale = { class = classId, spec = spec, name = name } }) end
local function feral() useScale(11, 2, "Feral (Damage)") end
feral()
local V = ns.SourceAdapters.RestedXPWeights.provides.LevelingValue

local sword = {
  equipLoc = "INVTYPE_2HWEAPON",
  stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 2, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 8 },
}

describe("RestedXP leveling weights", function()
  it("pick the set for the class, level band and the spec the plan's scale names", function()
    expect(V:Label()).to_equal("Druid Speedrun 10-19 Feral Combat")
    expect(V:Score(sword)).to_equal(5 * 2 + 8 * 10)
    level = 25
    expect(V:Score(sword)).to_equal(5 * 3)
    level = 15
  end)

  it("use the Hardcore sets when the character follows the survival route", function()
    TauracleCharacter = { safe = true }
    expect(V:Label()).to_equal("Druid Hardcore 10-19 Feral Combat")
    expect(V:Score(sword)).to_equal(2 * 4)
    TauracleCharacter = nil
  end)

  it("use the Speedrun set on the survival route where there is no Hardcore set", function()
    TauracleCharacter, level = { safe = true }, 25
    local label, score = V:Label(), V:Score(sword)
    TauracleCharacter, level = nil, 15
    expect(label).to_equal("Druid Speedrun 20-29 Feral Combat")
    expect(score).to_equal(5 * 3)
  end)

  it("answer nothing for a spec no set names, instead of another spec's weights", function()
    useScale(11, 4, "Restoration")
    local label, score = V:Label(), V:Score(sword)
    feral()
    expect(label).to_be_nil()
    expect(score).to_be_nil()
  end)

  it("find either spec of a set that names two", function()
    class = "WARRIOR"
    for spec, name in ipairs({ "Arms", "Fury" }) do
      useScale(1, spec, name)
      expect(V:Label()).to_equal("Warrior 10-19 Arms/Fury")
    end
    class = "DRUID"
    feral()
  end)

  it("match a spec by whole words: a name that only begins another spec's name is not that spec", function()
    local all, safe = ns.RXPStatWeights, ns.Plan:Get().scale
    ns.RXPStatWeights = {
      {
        class = "DRUID",
        spec = "Beast Mastery/Marksmanship",
        kind = "Speedrun",
        min = 10,
        max = 19,
        title = "T",
        weights = {},
      },
      { class = "DRUID", spec = "Balanced Feral", kind = "Speedrun", min = 10, max = 19, title = "T", weights = {} },
    }
    local function label(name)
      useScale(11, 1, name)
      return V:Label()
    end
    expect({ label("Beast Mastery"), label("Marksmanship") }).to_equal({
      "T Beast Mastery/Marksmanship",
      "T Beast Mastery/Marksmanship",
    })
    for _, name in ipairs({ "Mark", "Beast Slaying", "Balance", "Feral (Damage)" }) do
      expect(label(name)).to_be_nil()
    end
    ns.RXPStatWeights = all
    ns.Plan:Use({ scale = safe })
  end)

  it("read spell damage reported as spell power", function()
    useScale(11, 1, "Balance")
    expect(V:Score({ equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_SPELL_POWER_SHORT = 6 } })).to_equal(12)
    feral()
  end)

  it("weigh a ranged weapon's DPS and speed with the ranged keys, and a class-wide set wins over spec names", function()
    class = "HUNTER"
    local gun = { equipLoc = "INVTYPE_RANGEDRIGHT", stats = {}, weapon = { min = 10, max = 20, speed = 2 } }
    expect(V:Score(gun)).to_equal(41.5)
    expect(V:Label()).to_equal("Hunter Speedrun 10-19")
    class = "DRUID"
  end)

  it("answer nothing outside every band", function()
    level = 70
    expect(V:Score(sword)).to_be_nil()
    level = 15
  end)
end)
