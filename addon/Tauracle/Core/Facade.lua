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
