-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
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

local ns = __addon_ns
local G, TestGear = Tauracle.Gear, ns.TestGear
local player, link, wear, as = TestGear.player, TestGear.link, TestGear.wear, TestGear.as

describe("Quest reward advice", function()
  it("lists every upgrade among the choices, picks the biggest, and records the advice", function()
    as(11)
    wear({ [5] = 1, [2] = 10 })
    local advice = G:AdviseRewards(77, { link(3), link(2), link(5), link(12) })
    expect(#advice.upgrades).to_equal(2)
    expect(advice.upgrades[1].index).to_equal(2)
    expect(advice.upgrades[2].index).to_equal(4)
    expect(advice.best).to_equal(2)
    expect(advice.vendor).to_be_nil()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("reward-pick")
    expect(last.data.best).to_equal(2)
    expect(last.data.upgrades).to_equal(2)
  end)

  it("picks by the points a reward adds, not the percent over a weak item or the empty slot it fills", function()
    as(11)
    wear({ [5] = 1, [2] = 10, [11] = 23, [12] = 23 })
    expect(G:AdviseRewards(92, { link(20), link(2), link(42) }).best).to_equal(1)
    expect(G:AdviseRewards(93, { link(42), link(2) }).best).to_equal(2)
  end)

  it("points at the choice that sells for most when none is an upgrade", function()
    as(11)
    wear({ [5] = 2, [2] = 10 })
    player.sellPrice = { [1] = 120, [11] = 300 }
    local advice = G:AdviseRewards(78, { link(1), link(11), link(3) })
    expect(#advice.upgrades).to_equal(0)
    expect(advice.best).to_be_nil()
    expect(advice.vendor).to_equal(2)
  end)

  it(
    "picks a reward that becomes an upgrade at a later level over selling one, but after an upgrade that fits now",
    function()
      as(11, 34)
      wear({ [5] = 1, [2] = 10 })
      player.sellPrice = { [11] = 300 }
      local advice = G:AdviseRewards(80, { link(11), link(6) })
      expect({ advice.best, advice.bestFrom }).to_equal({ 2, 35 })
      expect(advice.upgrades[1].fromLevel).to_equal(35)
      expect(advice.vendor).to_be_nil()
      for _, order in ipairs({ { link(6), link(12) }, { link(12), link(6) } }) do
        advice = G:AdviseRewards(81, order)
        expect(order[advice.best]).to_equal(link(12))
        expect(advice.bestFrom).to_be_nil()
        for _, u in ipairs(advice.upgrades) do
          expect(u.fromLevel).to_equal(order[u.index] == link(6) and 35 or nil)
        end
      end
      player.sellPrice = {}
    end
  )

  it(
    "flags the choices its score does not settle: not compared, or with an effect or wand damage it does not count",
    function()
      as(1)
      wear({ [16] = 60, [5] = 2 })
      player.sellPrice = { [1] = 120 }
      local advice = G:AdviseRewards(90, { link(1), link(61), link(70) })
      player.sellPrice = {}
      expect(advice.vendor).to_equal(1)
      expect(advice.unsettled).to_equal({ 2, 3 })
      expect(G:AdviseRewards(91, { link(1) }).unsettled).to_equal({})
    end
  )

  it(
    "flags a smaller upgrade whose effect or random stats its score leaves out, but not the pick for its own",
    function()
      as(11)
      wear({ [2] = 10 })
      local advice = G:AdviseRewards(95, { link(2), link(70), link(12) })
      expect({ advice.best, #advice.upgrades, advice.unsettled }).to_equal({ 1, 3, { 2 } })
      expect(G:AdviseRewards(96, { link(70) }).unsettled).to_equal({})
    end
  )

  it("says which weapon skill the pick still needs", function()
    as(11)
    wear({ [16] = 4 })
    player.skills = { [136] = 130 }
    local untrained = G:AdviseRewards(97, { link(87), link(70) })
    local last = TauracleJournal.entries[#TauracleJournal.entries].data
    local noted = { last.train, last.unsettled }
    player.skills = { [136] = 130, [160] = 1 }
    local trained = G:AdviseRewards(97, { link(87), link(1) })
    player.skills = {}
    expect(noted).to_equal({ "Two-Handed Maces", { 2 } })
    expect({ untrained.best, untrained.bestTrain }).to_equal({ 1, "Two-Handed Maces" })
    expect({ trained.best, trained.bestTrain }).to_equal({ 1, nil })
  end)

  it("marks trinkets and points at no sale when a choice is a trinket", function()
    as(11)
    wear({ [5] = 2, [2] = 10 })
    player.sellPrice = { [1] = 120, [30] = 50 }
    local advice = G:AdviseRewards(79, { link(1), link(30) })
    expect(advice.trinkets).to_equal({ 2 })
    expect(advice.vendor).to_be_nil()
    player.sellPrice = {}
  end)
end)
