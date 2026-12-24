-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Display/MapPins.lua

-- Owner decision D41: the map shows the aggregated data's winning values only, so no pin tooltip names the source
-- addon or database behind it, whatever its layer, its source's trust, or whether it brings its own lines.
local ns = __addon_ns

local LAYERS = { "route", "turnins", "quests", "objectives", "dangers", "townsfolk", "gathering" }
local PROVENANCE = {
  verified = { sourceId = "QuestieDB", trust = "verified", field = "QuestsOn" },
  unverified = { sourceId = "RestedXP", trust = "unverified", field = "Dangers" },
}

local function pin(layer, provenance, own)
  local p = {
    key = layer .. ":1",
    point = { uiMapId = 1413, x = 0.5, y = 0.5 },
    label = own and "" or "12",
    title = "Raptor Hunt",
    provenance = provenance,
    unverified = provenance.trust == "unverified" or nil,
  }
  if own then p.lines = { { "Raptor Hunt" }, { "Kill Sunscale Raptor", 1, 1, 1 } } end
  return p
end

local function said(lines)
  local out = {}
  for i, line in ipairs(lines) do
    out[i] = line[1]
  end
  return out
end

describe("Map pin tooltips name no data source", function()
  for _, layer in ipairs(LAYERS) do
    for trust, provenance in pairs(PROVENANCE) do
      it(
        layer .. ", " .. trust .. ": a title-and-level pin shows its title and level and nothing more",
        function()
          expect(said(ns.MapPins.TooltipLines({ pin(layer, provenance, false) }))).to_equal({
            "Raptor Hunt",
            "Level 12",
          })
        end
      )
      it(
        layer .. ", " .. trust .. ": a pin with its own lines shows those lines and nothing more",
        function()
          expect(said(ns.MapPins.TooltipLines({ pin(layer, provenance, true) }))).to_equal({
            "Raptor Hunt",
            "Kill Sunscale Raptor",
          })
        end
      )
    end
  end

  it("two merged pins from different sources that read the same show once, with how many", function()
    local herb = function(n, provenance)
      return {
        key = "node:" .. n,
        label = "",
        provenance = provenance,
        lines = { { "Silverleaf" }, { "Requires Herbalism (1)", 1, 1, 1 } },
      }
    end
    expect(said(ns.MapPins.TooltipLines({ herb(1, PROVENANCE.verified), herb(2, PROVENANCE.unverified) }))).to_equal({
      "Silverleaf (2)",
      "Requires Herbalism (1)",
    })
  end)
end)
