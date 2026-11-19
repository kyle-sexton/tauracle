-- The addon's one entry point. Each feature slice registers here; callers reach slices only through it.
local _, ns = ...

local Facade = {}

function Facade:Register(name, slice)
  if rawget(self, name) ~= nil then
    error("Tauracle: " .. name .. " is already registered", 2)
  end
  self[name] = slice
  return slice
end

ns.Facade = Facade
Tauracle = Facade

-- The vendored and generated data files load before this one; each that did not shows in the boot trace. The route
-- data loads after login instead (Features/Route/Data.lua).
for _, key in ipairs({ "AreaToUiMap", "PawnScales", "RXPStatWeights", "TrainerSpells", "GatherObjects", "GatherNodes", "QuestiePolicy", "GeneratedPlan" }) do
  if ns[key] == nil then ns.Boot:Step("missing:" .. key) end
end
ns.Boot:Step("Core\\Facade.lua")
