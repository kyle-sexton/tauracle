-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

local ns = __addon_ns
local adapter = ns.SourceAdapters.TauracleData
local zones = adapter.provides.ZoneSource

describe("Tauracle_Data adapter", function()
  it("is down and answers nothing while Tauracle_Data is not loaded", function()
    TauracleData = nil
    local ok, detail = adapter.probe()
    expect(ok).to_equal(false)
    expect(detail).to_equal("no Tauracle_Data zones")
    expect(zones:UiMap(1)).to_be_nil()
    expect(zones:Zone(1)).to_be_nil()
    expect(zones:UiMaps()).to_equal({})
    expect(zones:AreasOn(1436)).to_equal({})
  end)

  it("maps an area to its uiMap and unpacks its row, with 0 read as unknown", function()
    TauracleData = {
      zones = {
        [1] = { 1426, 0, 1, 56, "Dun Morogh" },
        [2] = { 1436, 40, 0, 0, "Longshore" },
        [7] = { 1434, 0, 0, 0 },
        [40] = { 1436, 0, 10, 20, "Westfall" },
        [209] = { 0, 0, 22, 30, "Shadowfang Keep" },
      },
    }
    local ok, detail = adapter.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("zones=5")
    expect(zones:UiMap(2)).to_equal(1436)
    expect(zones:UiMap(209)).to_be_nil()
    expect(zones:UiMap(99)).to_be_nil()
    expect(zones:Zone(1)).to_equal({ uiMapId = 1426, minLevel = 1, maxLevel = 56, name = "Dun Morogh" })
    expect(zones:Zone(2)).to_equal({ uiMapId = 1436, parentAreaId = 40, name = "Longshore" })
    expect(zones:Zone(7)).to_equal({ uiMapId = 1434 })
    expect(zones:UiMaps()).to_equal({ 1426, 1434, 1436 })
    expect(zones:AreasOn(1436)).to_equal({ 2, 40 })
    expect(zones:Zone(209)).to_equal({ minLevel = 22, maxLevel = 30, name = "Shadowfang Keep" })
  end)
end)
