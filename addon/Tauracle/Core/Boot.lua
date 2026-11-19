-- Loads first. The boot trace: every Tauracle file adds its own path as its last statement, then the event
-- wiring and the load milestones follow, so a file that stopped partway shows as the step missing after it.
-- The game restores the save after every file has run, overwriting anything set earlier, so Flush (first
-- frame, and ADDON_LOADED) puts the list into TauracleCharacter.boot. `node tools/journal.mjs --boot` reads it.
local _, ns = ...

local Boot = { steps = {} }

function Boot:Step(name) self.steps[#self.steps + 1] = name end

--- Saves this boot's steps per character, counting boots; later steps land too (same table).
function Boot:Flush()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  if TauracleCharacter.boot == self.steps then return end
  TauracleCharacter.boot = self.steps
  TauracleCharacter.boots = (tonumber(TauracleCharacter.boots) or 0) + 1
end

ns.Boot = Boot
ns.Boot:Step("Core\\Boot.lua")
