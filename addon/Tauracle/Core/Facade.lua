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

for _, key in ipairs({ "AreaToUiMap", "PawnScales", "RXPStatWeights", "TrainerSpells", "GatherObjects", "GatherNodes", "QuestiePolicy", "GeneratedPlan" }) do
  if ns[key] == nil then ns.Boot:Step("missing:" .. key) end
end
ns.Boot:Step("Core\\Facade.lua")
