-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Features/Gear/ItemReader.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local R = ns.ItemReader
local function lines(...)
  local out = {}
  for i, l in ipairs({ ... }) do
    out[i] = type(l) == "table" and l or { left = l }
  end
  return out
end

describe("Item reader", function()
  it("adds an Equip: healing bonus the stat API left out, and leaves one it reported alone", function()
    local stats = {}
    R.FromLines(lines("Equip: Increases healing done by spells and effects by up to 22."), stats)
    expect(stats).to_equal({ ITEM_MOD_SPELL_HEALING_DONE_SHORT = 22 })
    stats = { ITEM_MOD_SPELL_HEALING_DONE_SHORT = 20 }
    R.FromLines(lines("Equip: Increases healing done by spells and effects by up to 22."), stats)
    expect(stats).to_equal({ ITEM_MOD_SPELL_HEALING_DONE_SHORT = 20 })
  end)

  it("reads damage and healing into both keys, but not spell damage the API already reported as spell power", function()
    local stats = { ITEM_MOD_SPELL_POWER_SHORT = 7 }
    R.FromLines(lines("Equip: Increases damage and healing done by magical spells and effects by up to 7."), stats)
    expect(stats).to_equal({ ITEM_MOD_SPELL_POWER_SHORT = 7, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 7 })
  end)

  it("reads Forever's percent hit line, school spell damage and all resistances", function()
    local stats = {}
    R.FromLines(
      lines(
        "Equip: Improves your chance to hit with all spells and attacks by 1%.",
        "Equip: Increases damage done by Fire spells and effects by up to 12.",
        "+5 All Resistances"
      ),
      stats
    )
    expect(stats).to_equal({
      ITEM_MOD_HIT_RATING_SHORT = 1,
      ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = 12,
      RESISTANCE2_NAME = 5,
      RESISTANCE3_NAME = 5,
      RESISTANCE4_NAME = 5,
      RESISTANCE5_NAME = 5,
      RESISTANCE6_NAME = 5,
    })
  end)

  it(
    "reads the lines Forever's items carry for healing with damage, avoidance, feral attack power and resistances",
    function()
      local function read(text)
        local stats = {}
        R.FromLines(lines(text), stats)
        return stats
      end
      expect(
        read("Equip: Increases healing done by up to 12 and damage done by up to 4 for all magical spells and effects.")
      ).to_equal({ ITEM_MOD_SPELL_HEALING_DONE_SHORT = 12, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 4 })
      expect(read("Equip: Increases your chance to Dodge an attack by 1.0%.")).to_equal({
        ITEM_MOD_DODGE_RATING_SHORT = 1,
      })
      expect(read("Equip: Increases your chance to Parry an attack by 1.0%.")).to_equal({
        ITEM_MOD_PARRY_RATING_SHORT = 1,
      })
      expect(read("Equip: Increases your chance to Block attacks with a shield by 2.0%.")).to_equal({
        ITEM_MOD_BLOCK_RATING_SHORT = 2,
      })
      expect(read("Equip: +59 Attack Power in Cat, Bear, and Dire Bear forms only.")).to_equal({
        ITEM_MOD_FERAL_ATTACK_POWER_SHORT = 59,
      })
      expect(read("+3 to All Resistances").RESISTANCE4_NAME).to_equal(3)
      expect(read("Equip: Restores 4 health every 5 sec.")).to_equal({ ITEM_MOD_HEALTH_REGEN_SHORT = 4 })
    end
  )

  it("adds the block value printed on a shield to the one its Equip line gives", function()
    local stats = {}
    local _, marks = R.FromLines(lines("511 Armor", "9 Block"), stats)
    expect({ stats, marks }).to_equal({ { ITEM_MOD_BLOCK_VALUE_SHORT = 9 }, {} })
    stats = {}
    R.FromLines(lines("30 Block", "Equip: Increases the Block Value of your shield by 12."), stats)
    expect(stats).to_equal({ ITEM_MOD_BLOCK_VALUE_SHORT = 42 })
  end)

  it("names the effects and random stats a score cannot count, and none of the lines it did count", function()
    local function uncounted(...)
      local _, marks = R.FromLines(lines(...), {})
      return { marks.effect or false, marks.random or false }
    end
    expect(uncounted("Equip: +10 Attack Power.", "+5 Stamina", "Requires Level 20")).to_equal({ false, false })
    for _, text in ipairs({
      "Chance on hit: Blasts a target for 42 Fire damage.",
      "Use: Increase Rage by 30. (5 Min Cooldown)",
      "Equip: +33 Attack Power against Beasts.",
      "(2) Set: +5 Attack Power.",
      "Set: +5 Attack Power.",
    }) do
      expect(uncounted("Equip: +10 Attack Power.", text)).to_equal({ true, false })
    end
    expect(uncounted("<Random additional stats>")).to_equal({ false, true })
  end)

  it("reads who may wear an item: its classes, a profession's rank and a standing", function()
    local _, marks = R.FromLines(
      lines(
        "Classes: Hunter, Druid",
        "Requires Level 28",
        "Requires Engineering (150)",
        "Requires Warsong Outriders - Honored"
      ),
      {}
    )
    expect(marks.classes).to_equal("Hunter, Druid")
    expect({ marks.skill, marks.rank }).to_equal({ "Engineering", 150 })
    expect(marks.standing).to_equal("Warsong Outriders - Honored")
    local _, none = R.FromLines(lines("Requires Level 28"), {})
    expect({ none.skill or false, none.standing or false, none.classes or false }).to_equal({ false, false, false })
  end)

  it("reads a weapon's damage range, school damage included, and its speed from the right-hand text", function()
    expect(R.FromLines(lines({ left = "12 - 20 Fire Damage", right = "Speed 2.60" }), {})).to_equal({
      min = 12,
      max = 20,
      speed = 2.6,
    })
    expect(R.FromLines(lines({ left = "41 - 77 Damage", right = "Speed 3.40" }), {})).to_equal({
      min = 41,
      max = 77,
      speed = 3.4,
    })
    expect(R.FromLines(lines("41 - 77 Damage"), {})).to_be_nil()
  end)

  it("reads a weapon's speed with the strings the client itself holds", function()
    ns.TestGlobals.DAMAGE_TEMPLATE, ns.TestGlobals.SINGLE_DAMAGE_TEMPLATE, ns.TestGlobals.DAMAGE_TEMPLATE_WITH_SCHOOL =
      "%s - %s Damage", "%s Damage", "%s - %s %s Damage"
    ns.TestGlobals.SPEED, ns.TestGlobals.WEAPON_SPEED = "Speed", "Attack Speed"
    expect(
      R.FromLines(lines({ left = "19 - 37 Damage", right = "Speed 2.00" }), {}, __addon_ns.ClientApi.ItemTextFormats())
    ).to_equal({ min = 19, max = 37, speed = 2 })
  end)

  it("builds its weapon patterns from the client's own format strings", function()
    local formats = { damage = "%s - %s Schaden", speed = "Tempo" }
    expect(R.FromLines(lines({ left = "3 - 9 Schaden", right = "Tempo 1,80" }), {}, formats)).to_equal({
      min = 3,
      max = 9,
      speed = 1.8,
    })
  end)
end)
