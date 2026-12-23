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

if ns.GeneratedPlan == nil then ns.Boot:Step("missing:GeneratedPlan") end
ns.Boot:Step("Core\\Facade.lua")
