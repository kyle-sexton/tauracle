local _, ns = ...

local Boot = { steps = {} }

function Boot:Step(name) self.steps[#self.steps + 1] = name end

function Boot:Flush()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  if TauracleCharacter.boot == self.steps then return end
  TauracleCharacter.boot = self.steps
  TauracleCharacter.boots = (tonumber(TauracleCharacter.boots) or 0) + 1
end

ns.Boot = Boot
ns.Boot:Step("Core\\Boot.lua")
