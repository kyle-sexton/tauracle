-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Display/MapPins.lua

local ns = __addon_ns
local verified = { sourceId = "QuestieDB", trust = "verified", field = "QuestsOn" }

local function objective(n, text)
  return {
    key = "objective:" .. n,
    collapse = true,
    noSource = true,
    provenance = verified,
    lines = { { "Raptor Pelts" }, { text, 1, 1, 1 } },
  }
end

local function merged(n, text)
  local pins = {}
  for i = 1, n do
    pins[i] = objective(i, text)
  end
  return ns.MapPins.TooltipLines(pins)
end

describe("MapPins merged objective label", function()
  local cases = {
    { n = 1, text = "Kill Sunscale Raptor", want = "Kill Sunscale Raptor" },
    { n = 2, text = "Kill Sunscale Raptor", want = "Kill Sunscale Raptor (2 spots)" },
    { n = 10, text = "Kill Sunscale Raptor", want = "Kill Sunscale Raptor (10 spots)" },
    { n = 1, text = "Kill Sunscale Raptor x6", want = "Kill Sunscale Raptor x6" },
    { n = 2, text = "Kill Sunscale Raptor x6", want = "Kill Sunscale Raptor x6 (2 spots)" },
    { n = 10, text = "Kill Sunscale Raptor x6", want = "Kill Sunscale Raptor x6 (10 spots)" },
  }
  for _, c in ipairs(cases) do
    it(
      string.format("labels %d merged pin(s) of %q as %q", c.n, c.text, c.want),
      function() expect(merged(c.n, c.text)).to_equal({ { "Raptor Pelts" }, { c.want, 1, 1, 1 } }) end
    )
  end
end)
