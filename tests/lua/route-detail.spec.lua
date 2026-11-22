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
-- loads: addon/Tauracle/Display/RouteLine.lua

local ns = __addon_ns
local RouteLine = ns.RouteLine
local DIM = "|cff9d9d9d"

local REASON = "A New Plague needs the A New Plague quest before it first"
local OTHER = "Betrayal from Within needs Blood Shards of Agamaggan first"

local function model(full, why, where) return { full = full, where = where, careful = {}, sources = {}, why = why } end

-- The hover panel says each line once: a step with no words of its own has its reasons as its first line already.
local CASES = {
  { "a reason that is the whole first line", model(REASON, { REASON }), REASON },
  { "a reason that is the first line before its place", model(REASON, { REASON }, "Tirisfal Glades 30.0, 40.0"), REASON .. " (Tirisfal Glades 30.0, 40.0)" },
  { "one of two reasons that is the first line", model(REASON, { REASON, OTHER }), REASON .. "\n" .. DIM .. OTHER .. "|r" },
  { "a reason the first line only holds part of", model("Kill boars - " .. REASON, { REASON }), "Kill boars - " .. REASON .. "\n" .. DIM .. REASON .. "|r" },
  { "a reason of its own", model("Kill boars", { OTHER }), "Kill boars\n" .. DIM .. OTHER .. "|r" },
}

describe("Route hover panel reasons", function()
  for _, case in ipairs(CASES) do
    it("shows " .. case[1] .. " once", function() expect(RouteLine.Detail(case[2])).to_equal(case[3]) end)
  end
end)
