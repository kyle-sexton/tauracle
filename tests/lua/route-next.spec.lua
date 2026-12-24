-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 23, game = "FOREVER", variant = "standard" }

describe("Route guides chained along #next", function()
  local function guide(name, next, extra)
    local g =
      { name = name, variant = "standard", next = next, steps = { { elements = {}, guards = {}, warnings = {} } } }
    for k, v in pairs(extra or {}) do
      g[k] = v
    end
    return g
  end
  local function chained(next)
    local guides = {
      guide("1-10 Start", next, { defaultfor = "Tauren" }),
      guide("10-20 B"),
      guide("10-20 C"),
      guide("10-20 D", nil, { faction = "Alliance" }),
    }
    local out = {}
    for _, s in ipairs(Port.Chain(guides, ctx)) do
      out[#out + 1] = s.guide
    end
    return out
  end

  local CASES = {
    {
      "the first entry whose filter applies",
      "10-20 B << Hunter;Group\\10-20 C << Druid;10-20 B",
      { "1-10 Start", "10-20 C" },
    },
    { "the last listed when none applies", "10-20 B << Hunter;Group\\10-20 C << Warrior", { "1-10 Start", "10-20 C" } },
    {
      "the last listed this route has when the last is not one of its guides",
      "10-20 C << Hunter;10-20 B << Warrior;10-20 D << Mage;10-20 Z",
      { "1-10 Start", "10-20 B" },
    },
    { "no next guide when no entry is one of its guides", "10-20 D << Hunter;10-20 Z", { "1-10 Start" } },
  }
  for _, case in ipairs(CASES) do
    it("takes " .. case[1], function() expect(chained(case[2])).to_equal(case[3]) end)
  end
end)
