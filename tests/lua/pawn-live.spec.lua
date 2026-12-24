-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Pawn.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Sources/Pawn/Live.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerClass = function() return "DRUID" end
ns.Plan:Use({ scale = { class = 11, spec = 2, name = "Feral (Damage)" } })
TauracleJournal = nil
ns.Journal:Init()
local Live = ns.PawnLive

local answers = {}
ns.TestGlobals.PawnGetItemData = function(link) return answers[link] and { Link = link } end
ns.TestGlobals.PawnIsItemAnUpgrade = function(item)
  local a = answers[item.Link]
  if a.notReady then return end
  return a.upgrades, nil, a.best, nil
end
ns.TestGlobals.PawnGetSingleValueFromItem = function(item)
  local a = answers[item.Link]
  return a.value, a.value
end

local pawnScored = { sourceId = "Pawn" }
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end

describe("Pawn compare", function()
  it("names the plan's scale the way Pawn does: provider, class token, spec number", function()
    expect(Live:ScaleName()).to_equal('"Classic":DRUID2')
    ns.Plan:Use({ scale = { class = 4, spec = 0 } })
    api.PlayerClass = function() return "ROGUE" end
    expect(Live:ScaleName()).to_equal('"Classic":ROGUE')
    ns.Plan:Use({ scale = { class = 11, spec = 2, name = "Feral (Damage)" } })
    api.PlayerClass = function() return "DRUID" end
  end)

  it("journals agreement when Pawn also calls the item an upgrade on the same scale", function()
    answers["[A]"] = { upgrades = { { ScaleName = '"Classic":DRUID2', PercentUpgrade = 0.5 } }, value = 30 }
    Live:Compare("[A]", { itemId = 1, isUpgrade = true, score = 30, percent = 0.5, provenance = pawnScored })
    expect(last().kind).to_equal("pawn-compare")
    expect(last().subject).to_equal("item:1")
    expect(last().data.status).to_equal("compared")
    expect(last().data.agree).to_equal(true)
    expect(last().data.pawnPercent).to_equal(0.5)
  end)

  it(
    "agrees with Pawn, which ignores required levels, on an upgrade for a later level, but not on an armor type to come",
    function()
      answers["[A]"] = { upgrades = { { ScaleName = '"Classic":DRUID2', PercentUpgrade = 0.5 } }, value = 30 }
      Live:Compare("[A]", { itemId = 1, isUpgrade = false, fromLevel = 35, score = 30, provenance = pawnScored })
      expect(last().data.agree).to_equal(true)
      answers["[M]"] = { value = 30 }
      Live:Compare("[M]", { itemId = 8, isUpgrade = false, wrongArmor = true, score = 30, provenance = pawnScored })
      expect(last().data.agree).to_equal(true)
    end
  )

  it("journals a disagreement when Pawn calls it an upgrade only on another scale", function()
    answers["[B]"] = { upgrades = { { ScaleName = '"Classic":DRUID3', PercentUpgrade = 0.2 } }, value = 12 }
    Live:Compare("[B]", { itemId = 2, isUpgrade = true, score = 12, provenance = pawnScored })
    expect(last().data.agree).to_equal(false)
    expect(last().data.pawn).to_equal(false)
    expect(last().data.tauracle).to_equal(true)
  end)

  it("counts Pawn's best-item answer for an equipped item as no upgrade, agreeing with Tauracle's", function()
    answers["[C]"] = { best = { ['"Classic":DRUID2'] = true }, value = 40 }
    Live:Compare("[C]", { itemId = 3, isUpgrade = false, equipped = true, score = 40, provenance = pawnScored })
    expect(last().data.agree).to_equal(true)
  end)

  it(
    "skips, with the reason, an item Pawn cannot judge yet, a scale Pawn hides, and a verdict Pawn's scale did not score",
    function()
      answers["[D]"] = { notReady = true }
      Live:Compare("[D]", { itemId = 4, isUpgrade = false, score = 1, provenance = pawnScored })
      expect({ last().data.status, last().data.reason }).to_equal({ "skipped", "pawn-not-ready" })
      Live:Compare("[D]", { itemId = 7, isUpgrade = false, equipped = true, score = 1, provenance = pawnScored })
      expect(last().data.reason).to_equal("pawn-silent-equipped")
      answers["[E]"] = { upgrades = nil, value = nil }
      Live:Compare("[E]", { itemId = 5, isUpgrade = false, score = 1, provenance = pawnScored })
      expect(last().data.reason).to_equal("scale-hidden-in-pawn")
      answers["[F]"] = { value = 3 }
      Live:Compare("[F]", { itemId = 6, isUpgrade = false, score = 3, provenance = { sourceId = "RestedXPWeights" } })
      expect(last().data.reason).to_equal("not-pawn-scored")
    end
  )

  it("journals nothing while Pawn is not loaded", function()
    local saved = PawnIsItemAnUpgrade
    ns.TestGlobals.PawnIsItemAnUpgrade = nil
    local before = #TauracleJournal.entries
    Live:Compare("[A]", { itemId = 1, isUpgrade = true, score = 30, provenance = pawnScored })
    expect(#TauracleJournal.entries).to_equal(before)
    ns.TestGlobals.PawnIsItemAnUpgrade = saved
  end)
end)
