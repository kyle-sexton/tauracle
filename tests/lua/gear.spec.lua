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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Sources/Pawn/Adapter.lua
-- loads: addon/Tauracle/Sources/RestedXP/Weights.lua
-- loads: addon/Tauracle/Features/Gear/ItemReader.lua
-- loads: addon/Tauracle/Features/Gear/Service.lua
-- loads: tests/lua/support/Gear.lua
-- json: data/research/best-armor.json __bestArmor

local ns = __addon_ns
local G, TestGear = Tauracle.Gear, ns.TestGear
local player, link, wear, as, judge = TestGear.player, TestGear.link, TestGear.wear, TestGear.as, TestGear.judge
local api = ns.ClientApi

ns.GeneratedPlan.bestArmor = {}
for class, c in pairs(__bestArmor.classes) do
  ns.GeneratedPlan.bestArmor[class] = {}
  for name, from in pairs(c.from) do
    ns.GeneratedPlan.bestArmor[class][({ Cloth = 1, Leather = 2, Mail = 3, Plate = 4 })[name]] = from
  end
end

describe("Gear service", function()
  it("scores an item on the plan's Pawn scale and gives the gain over the equipped item as a percent", function()
    as(11)
    wear({ [5] = 1 })
    local v = judge(2)
    expect(v.score).to_equal(5 * 2 + 3 * 0.5)
    expect(v.equippedScore).to_equal(4)
    expect(v.isUpgrade).to_equal(true)
    expect(v.percent).to_equal(1.875)
    expect(v.versus).to_equal("Chest")
    expect(v.scale).to_equal("Feral (Damage)")
    expect(v.provenance.sourceId).to_equal("Pawn")
  end)

  it("compares both sides unenchanted: the equipped chest's enchant adds nothing to what it is worth", function()
    as(11)
    wear({ [5] = link(1, "55") })
    expect(judge(2).equippedScore).to_equal(4)
  end)

  it("never calls the equipped item its own upgrade, enchanted or not", function()
    as(11)
    wear({ [5] = link(1, "55") })
    local v = judge(1)
    expect(v.equipped).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("calls neither equipped ring an upgrade, and compares a new ring with the weaker one", function()
    as(11)
    wear({ [11] = 20, [12] = 21 })
    expect(judge(20).equipped).to_equal(true)
    expect(judge(21).equipped).to_equal(true)
    expect(judge(20).isUpgrade).to_equal(false)
    local c = judge(22)
    expect(c.isUpgrade).to_equal(true)
    expect(c.equippedScore).to_equal(10)
    expect(c.versus).to_equal("Ring B")
    expect(c.percent).to_equal(0.5)
    expect(judge(23).isUpgrade).to_equal(false)
  end)

  it("calls any ring an upgrade while a ring slot is empty", function()
    as(11)
    wear({ [11] = 20 })
    local v = judge(23)
    expect(v.emptySlot).to_equal(true)
    expect(v.isUpgrade).to_equal(true)
  end)

  it("gives trinkets no score verdict", function()
    as(11)
    wear({})
    local v = judge(30)
    expect(v.trinket).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("needs a gain of at least 0.5%: 100.4 over 100 is not an upgrade, 100.6 is", function()
    as(11)
    wear({ [2] = 10 })
    expect(judge(11).isUpgrade).to_equal(false)
    local v = judge(12)
    expect(v.isUpgrade).to_equal(true)
    expect(math.floor(v.percent * 10000 + 0.5)).to_equal(60)
  end)

  it("gives no verdict until the item's data loads, and none while an equipped item's has not", function()
    as(11)
    wear({})
    local v = judge(40)
    expect(v.pending).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
    expect(v.score).to_be_nil()
    wear({ [15] = 41 })
    local c = judge(42)
    expect(c.pending).to_equal(true)
    expect(c.isUpgrade).to_equal(false)
  end)

  it("calls an item above the character's level an upgrade from the level it can be worn, not now", function()
    as(11, 34)
    wear({ [5] = 1 })
    local v = judge(6)
    expect(v.isUpgrade).to_equal(false)
    expect(v.fromLevel).to_equal(35)
    expect(v.percent).to_equal(0.5)
    as(11, 35)
    v = judge(6)
    expect(v.isUpgrade).to_equal(true)
    expect(v.fromLevel).to_be_nil()
    as(11, 34)
    wear({ [5] = 2 })
    expect(judge(6).fromLevel).to_be_nil()
  end)

  it("gives no verdict while the client has not said what level an item needs", function()
    as(11)
    wear({ [5] = 1 })
    local read = api.ItemMinLevel
    api.ItemMinLevel = function() return nil end
    local v = judge(2)
    api.ItemMinLevel = read
    expect(v.pending).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("marks an item the scale gives a never-usable weight as one the class can't use", function()
    as(11)
    wear({})
    local v = judge(45)
    expect(v.usable).to_equal(false)
    expect(v.score).to_equal(0)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("marks armor the plan rules out as unusable, whatever its stats", function()
    as(11)
    wear({})
    local v = judge(3)
    expect(v.usable).to_equal(false)
    expect(v.isUpgrade).to_equal(false)
  end)

  it(
    "lets every class wear a cloak, which the game files as cloth, even when the plan's armor list has no cloth",
    function()
      as(7)
      wear({})
      expect(judge(42).usable).to_equal(true)
      expect(judge(43).usable).to_equal(false)
    end
  )

  it("counts melee weapon DPS with the melee weight", function()
    as(11)
    wear({})
    expect(judge(4).score).to_equal(42)
  end)

  it("returns nil for an item that is not gear", function() expect(judge(5)).to_be_nil() end)

  it("uses the spec the character saved instead of the class default", function()
    as(11)
    wear({})
    TauracleCharacter = { spec = 3 }
    expect(judge(2).scale).to_equal("Feral (Tank)")
    expect(judge(2).score).to_equal(3)
    TauracleCharacter = nil
  end)

  it("has no scale for a class with no plan", function()
    as(5)
    wear({})
    expect(judge(2).score).to_be_nil()
  end)
end)

describe("Gear service, ranged slot", function()
  it("gives guns, crossbows, bows and thrown weapons a verdict against the ranged slot", function()
    as(3)
    wear({ [18] = 51 })
    for _, id in ipairs({ 50, 53, 52 }) do
      expect(judge(id).equippedScore).to_equal(30)
    end
    expect(judge(51).equipped).to_equal(true)
  end)

  it("scores ranged weapon DPS with the ranged weight, not the melee one", function()
    as(3)
    wear({ [18] = 51 })
    local gun = judge(50)
    expect(gun.score).to_equal(7.5 * 6)
    expect(gun.isUpgrade).to_equal(true)
    expect(gun.percent).to_equal(0.5)
    expect(gun.versus).to_equal("Bow")
    expect(judge(52).isUpgrade).to_equal(false)
  end)
end)

describe("Gear service, armor and handedness", function()
  it("does not offer mail to a hunter until level 40", function()
    as(3, 39)
    wear({ [5] = 1 })
    expect(judge(55).wrongArmor).to_equal(true)
    expect(judge(55).isUpgrade).to_equal(false)
    expect(G:AdviseRewards(82, { link(55) }).best).to_be_nil()
    as(3, 40)
    wear({ [5] = 1 })
    expect(judge(55).isUpgrade).to_equal(true)
  end)

  it("offers no one-hander while a two-hander is equipped", function()
    as(1)
    wear({ [16] = 60 })
    local v = judge(61)
    expect(v.wrongHand).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("offers no two-hander while a one-hander is equipped, and fills an empty off hand with a one-hander", function()
    as(1)
    wear({ [16] = 62 })
    expect(judge(63).wrongHand).to_equal(true)
    local v = judge(61)
    expect(v.emptySlot).to_equal(true)
    expect(v.isUpgrade).to_equal(true)
  end)

  it("gives both scores when it does not compare across handedness: the worn side is every weapon in hand", function()
    as(1)
    wear({ [16] = 60 })
    local v = judge(61)
    expect({ v.score, v.equippedScore, v.versus }).to_equal({ 80, 40, "Greatsword" })
    wear({ [16] = 62, [17] = 66 })
    v = judge(63)
    expect({ v.wrongHand, v.score, v.equippedScore }).to_equal({ true, 120, 22 })
  end)

  it("puts a second weapon in the off hand only for a character who can dual wield", function()
    player.dualWields = false
    as(1)
    wear({ [16] = 62 })
    local second, blade = judge(61), judge(65)
    player.dualWields = true
    expect(second.emptySlot).to_be_nil()
    expect({ second.isUpgrade, second.versus }).to_equal({ true, "Mace" })
    expect({ blade.isUpgrade, blade.train }).to_equal({ false, "Dual Wield" })
    expect(judge(65).isUpgrade).to_equal(true)
  end)

  it(
    "leaves an off-hand weapon open until Dual Wield is trained, for a rogue as well, and never for a class that cannot train it",
    function()
      player.dualWields = false
      as(1, 12)
      wear({ [16] = 62 })
      local warrior = judge(65)
      wear({ [16] = 63 })
      local twoHanded = judge(65)
      as(4, 8)
      wear({ [16] = 68 })
      local rogue = judge(65)
      as(7, 12)
      wear({ [16] = 62 })
      local shaman = judge(65)
      player.dualWields = true
      expect({ warrior.notYet, warrior.unsettled }).to_equal({ true, true })
      expect({ twoHanded.wrongHand, twoHanded.train, twoHanded.unsettled }).to_equal({ true, "Dual Wield", nil })
      expect({ rogue.usable, rogue.train, rogue.notYet, rogue.unsettled }).to_equal({ true, "Dual Wield", true, true })
      expect({ shaman.usable, shaman.unsettled }).to_equal({ false, nil })
    end
  )

  it(
    "names the weapon skill a character has yet to train, and none while the client lists no weapon skill at all",
    function()
      as(11)
      wear({ [16] = 4 })
      player.skills = { [136] = 130 }
      local trained, untrained = judge(4), judge(62)
      player.skills = {}
      expect(trained.train).to_be_nil()
      expect(untrained.train).to_equal("Maces")
      expect(judge(62).train).to_be_nil()
    end
  )

  it("compares a one-hander with the main hand only when the scale rules out the off hand", function()
    as(7)
    wear({ [16] = 62 })
    local v = judge(61)
    expect(v.emptySlot).to_be_nil()
    expect(v.equippedScore).to_equal(15)
    expect(v.percent).to_equal(3)
  end)

  it("scores a weapon from its tooltip damage range and speed when the stats carry no DPS", function()
    as(1)
    wear({})
    expect(judge(64).score).to_equal(60)
  end)
end)

describe("Gear service, who may wear it", function()
  it("offers an item limited to other classes to none of them", function()
    as(11)
    wear({})
    expect({ judge(80).usable, judge(80).isUpgrade }).to_equal({ false, false })
    as(3)
    wear({})
    expect(judge(80).isUpgrade).to_equal(true)
  end)

  it("offers an item behind a profession only from the rank it asks for", function()
    as(11)
    wear({})
    local without = judge(81)
    expect({ without.isUpgrade, without.needs }).to_equal({ false, "it requires Engineering (150)" })
    player.skills = { [202] = 149 }
    expect(judge(81).isUpgrade).to_equal(false)
    player.skills = { [202] = 150 }
    expect(judge(81).isUpgrade).to_equal(true)
    player.skills = {}
  end)

  it("names a missing profession rank on a trinket and on a weapon of the other handedness as well", function()
    as(1)
    wear({ [16] = 60 })
    local seen = {}
    for i, id in ipairs({ 83, 84, 85 }) do
      local v = judge(id)
      seen[i] = { v.needs, v.trinket or false, v.wrongHand or false, v.unsettled or false }
    end
    local needs = "it requires Engineering (150)"
    expect(seen).to_equal({
      { needs, false, false, false },
      { needs, false, false, false },
      { needs, false, false, false },
    })
    player.skills = { [202] = 150 }
    expect({ judge(83).trinket, judge(84).wrongHand, judge(85).needs }).to_equal({ true, true, nil })
    player.skills = {}
  end)

  it("leaves an item open while its profession is known at a lower rank, which can still rise", function()
    as(11)
    wear({})
    player.skills = { [202] = 149 }
    local known = judge(81)
    player.skills = { [171] = 300 }
    local other = judge(81)
    player.skills = {}
    expect({ known.needs, known.unsettled }).to_equal({ "it requires Engineering (150)", true })
    expect({ other.needs, other.unsettled }).to_equal({ "it requires Engineering (150)", nil })
  end)

  it("still calls a worn item equipped while the client has not said what rank its profession has", function()
    as(11)
    wear({ [1] = 81 })
    expect({ judge(81).equipped, judge(81).needs }).to_equal({ true, nil })
  end)

  it("marks no trinket or relic the class cannot use among the rewards", function()
    as(11)
    wear({ [5] = 2 })
    player.sellPrice = { [1] = 120 }
    local advice = G:AdviseRewards(94, { link(1), link(86) })
    player.sellPrice = {}
    expect({ #advice.trinkets, advice.vendor }).to_equal({ 0, 1 })
  end)

  it("names the standing a vendor asks for", function()
    as(11)
    wear({})
    local v = judge(82)
    expect({ v.isUpgrade, v.standing }).to_equal({ true, "Warsong Outriders - Honored" })
  end)
end)

describe("Gear service, off hand and abilities", function()
  it(
    "weighs a rogue's off hand on the scale made for it, where a fast weapon beats a harder-hitting slow one",
    function()
      as(4)
      wear({ [16] = 67, [17] = 67 })
      local v = judge(68)
      expect({ v.offHand, v.isUpgrade, v.score, v.equippedScore }).to_equal({ true, true, 18, -10 })
      wear({ [16] = 68, [17] = 68 })
      v = judge(67)
      expect({ v.offHand or false, v.isUpgrade, v.versus }).to_equal({ false, true, "Fast Dagger" })
      expect(judge(68).equipped).to_equal(true)
      wear({ [16] = 67, [17] = 68 })
      expect(judge(68).equipped).to_equal(true)
      wear({ [16] = 67 })
      v = judge(69)
      expect({ v.usable, v.isUpgrade, v.emptySlot }).to_equal({ true, true, true })
      player.dualWields = false
      v = judge(68)
      player.dualWields = true
      expect(v.isUpgrade).to_equal(false)
    end
  )

  it("asks the same 0.5% of a worn weapon that scores below zero: -9.96 over -10 is no upgrade, -9.94 is", function()
    as(4)
    wear({ [16] = 67, [17] = 67 })
    local near, over = judge(88), judge(89)
    expect({ near.equippedScore, near.isUpgrade }).to_equal({ -10, false })
    expect({ over.equippedScore, over.isUpgrade }).to_equal({ -10, true })
  end)

  it(
    "offers no weapon that a known ability cannot be used with: Auto Shot with a thrown weapon, Mutilate without daggers",
    function()
      as(3)
      wear({ [18] = 52 })
      player.knows = { [75] = true }
      expect(judge(52).equipped).to_equal(true)
      wear({})
      expect({ judge(52).isUpgrade, judge(52).needs, judge(51).isUpgrade }).to_equal({
        false,
        "Auto Shot needs a bow, gun or crossbow",
        true,
      })
      as(4)
      wear({ [16] = 68 })
      player.knows = { [1329] = true }
      local sword = judge(67)
      player.knows = {}
      expect({ sword.isUpgrade, sword.needs }).to_equal({ false, "Mutilate needs daggers" })
      expect(judge(67).isUpgrade).to_equal(true)
    end
  )
end)

describe("Gear service, what a score cannot count", function()
  it("flags an effect or random stats on the item, and an effect on the one it would replace", function()
    as(11)
    wear({ [5] = 70 })
    expect(judge(2).wornEffect).to_equal(true)
    expect(judge(2).effect).to_be_nil()
    expect(judge(71).random).to_equal(true)
    wear({ [5] = 1 })
    local v = judge(70)
    expect({ v.effect, v.isUpgrade, v.wornEffect or false }).to_equal({ true, false, false })
  end)

  it(
    "settles a weapon of the other handedness by its lower score only when that leaves out no effect or random stats",
    function()
      local function unsettled(id) return judge(id).unsettled == true end
      as(1)
      wear({ [16] = 60 })
      expect({ unsettled(62), unsettled(76), unsettled(77), unsettled(78), unsettled(61) }).to_equal({
        false,
        true,
        true,
        true,
        true,
      })
      wear({ [16] = 61, [17] = 66 })
      expect({ unsettled(4), unsettled(79), unsettled(63) }).to_equal({ false, true, true })
    end
  )

  it("flags an effect on any weapon in hand when it gives both scores", function()
    as(1)
    wear({ [16] = 79 })
    expect(judge(62).wornEffect).to_equal(true)
    wear({ [16] = 62, [17] = 77 })
    expect(judge(63).wornEffect).to_equal(true)
    wear({ [16] = 62, [17] = 66 })
    expect(judge(63).wornEffect).to_be_nil()
  end)

  it("gives an idol no verdict, like a trinket, and says when a slot for either is empty", function()
    as(11)
    wear({})
    local idol, trinket = judge(73), judge(30)
    expect({ idol.relic, idol.isUpgrade, idol.emptySlot }).to_equal({ true, false, true })
    expect({ trinket.trinket, trinket.emptySlot }).to_equal({ true, true })
    wear({ [13] = 30, [14] = 30, [18] = 73 })
    expect(judge(30).emptySlot).to_be_nil()
    expect(judge(73).emptySlot).to_be_nil()
  end)

  it("gives a wand's damage beside the worn one's, which a caster's scale leaves out", function()
    as(8)
    wear({ [18] = 74 })
    local v = judge(75)
    expect({ v.isUpgrade, v.dps, v.wornDps }).to_equal({ false, 31, 15.2 })
    as(3)
    wear({ [18] = 51 })
    expect(judge(50).dps).to_be_nil()
  end)

  it("never offers a second copy of a unique item that is worn, whatever its link", function()
    as(11)
    wear({ [11] = "item:72::::::::30:1484" })
    local v = G:EvaluateItem("item:72::::::::30:1484::5")
    expect({ v.equipped, v.isUpgrade }).to_equal({ true, false })
    wear({ [11] = "item:23::::::::30:1484" })
    expect(G:EvaluateItem("item:23::::::::30:1484::5").isUpgrade).to_equal(true)
  end)
end)

describe("Gear service, leveling weights", function()
  it("scores with RestedXP's level band only once the player switches leveling weights on", function()
    as(11)
    wear({ [5] = 1 })
    expect(judge(2).score).to_equal(11.5)
    ns.Features:Set("gearLevelingWeights", true)
    local v = judge(2)
    expect(v.score).to_equal(50)
    expect(v.equippedScore).to_equal(0)
    expect(v.scale).to_equal("Druid Speedrun 1-60")
    expect(v.provenance.sourceId).to_equal("RestedXPWeights")
    ns.Features:Set("gearLevelingWeights", false)
  end)

  it(
    "weighs a rogue's weapon against both hands on the leveling weights, whose one set covers the off hand too",
    function()
      as(4)
      wear({ [16] = 61, [17] = 69 })
      ns.Features:Set("gearLevelingWeights", true)
      local blade, dagger = judge(65), judge(68)
      ns.Features:Set("gearLevelingWeights", false)
      expect({ blade.usable, blade.isUpgrade, blade.score, blade.equippedScore, blade.versus }).to_equal({
        true,
        true,
        20,
        6,
        "Left Blade",
      })
      expect({ dagger.usable, dagger.isUpgrade, dagger.score, dagger.versus }).to_equal({ true, true, 8, "Left Blade" })
    end
  )
end)

describe("Gear service, random suffixes", function()
  it("treats another suffix of the equipped item as a different item, compared like any other", function()
    as(11)
    wear({ [5] = link(1, "55", "7") })
    local v = G:EvaluateItem(link(1, nil, "8"))
    expect(v.equipped).to_be_nil()
    expect(v.equippedScore).to_equal(4)
    expect(G:EvaluateItem(link(1, nil, "7")).equipped).to_equal(true)
  end)
end)
