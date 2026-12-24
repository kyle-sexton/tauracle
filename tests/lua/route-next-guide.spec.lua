-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Display/RouteLine.lua

local ns = __addon_ns
local RouteLine = ns.RouteLine

local CURRENT = "17-22 Stonetalon/Barrens/Ashenvale"

local CASES = {
  { "the same guide keeps the plain number", { guide = CURRENT, index = 268 }, "268 · Get it" },
  {
    "another guide is named with its index",
    { guide = "22-25 Hillsbrad", index = 10 },
    "22-25 Hillsbrad #10 · Get it",
  },
  {
    "an inserted stop has no number",
    { guide = "22-25 Hillsbrad", index = 10, variant = "inserted" },
    "Train · Get it",
  },
  {
    "a long guide name is cut",
    { guide = "20-23 Barrens/Ashenvale/Stranglethorn", index = 185 },
    "20-23 Barrens/Ash... #185 · Get it",
  },
  { "an Alliance guide", { guide = "20-23 Darkshore", index = 7 }, "20-23 Darkshore #7 · Get it" },
  { "a Horde guide", { guide = "12-20 Barrens", index = 42 }, "12-20 Barrens #42 · Get it" },
}

describe("Next list guide labels", function()
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local step = c[2]
      local inserted = step.variant == "inserted"
      local model = {
        number = not inserted and step.index or nil,
        label = inserted and "Train" or nil,
        action = "Get it",
        more = 0,
        progress = {},
        brief = {},
        guideTag = RouteLine.GuideTag(step, CURRENT),
      }
      expect(RouteLine.Headline(model, true)).to_equal(c[3])
    end)
  end
end)
