-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi.lua
-- loads: addon/Tauracle/Display/MapPins.lua

local ns = __addon_ns
local drawn, cleared = {}, 0
ns.MapPins.renderer = {
  Clear = function(_, layer) cleared = cleared + 1 drawn = {} end,
  Draw = function(_, layer, pin) drawn[#drawn + 1] = pin end,
}

local verified = { sourceId = "QuestieDB", trust = "verified", field = "QuestsOn" }
local unverified = { sourceId = "Other", trust = "unverified", field = "QuestsOn" }

describe("MapPins", function()
  it("draws one pin per key, so two sources for one spot show once", function()
    ns.MapPins:Replace("quests", {
      { key = "quest:2:1438:0.50:0.25", point = { uiMapId = 1438, x = 0.5, y = 0.25 }, label = "30", provenance = verified },
      { key = "quest:2:1438:0.50:0.25", point = { uiMapId = 1438, x = 0.5, y = 0.25 }, label = "30", provenance = unverified },
    })
    expect(#drawn).to_equal(1)
    expect(drawn[1].provenance.sourceId).to_equal("QuestieDB")
  end)

  it("clears the layer before drawing its new pins", function()
    cleared = 0
    ns.MapPins:Replace("quests", {})
    expect(cleared).to_equal(1)
    expect(#drawn).to_equal(0)
  end)

  it("draws two sources for one gathering node as one pin", function()
    ns.MapPins:Replace("gathering", {
      { key = "node:1413:0.500:0.250", point = { uiMapId = 1413, x = 0.5, y = 0.25 }, label = "", icon = "Ore\\copper", provenance = verified },
      { key = "node:1413:0.500:0.250", point = { uiMapId = 1413, x = 0.5001, y = 0.2501 }, label = "", icon = "Ore\\copper", provenance = unverified },
    })
    expect(#drawn).to_equal(1)
  end)

  it("marks a pin unverified when its source is untrusted", function()
    ns.MapPins:Replace("quests", { { key = "a", point = { uiMapId = 1, x = 0, y = 0 }, label = "5", provenance = unverified } })
    expect(drawn[1].unverified).to_equal(true)
  end)
end)
