local _, ns = ...

local Boot = { steps = {} }

function Boot:Step(name) self.steps[#self.steps + 1] = name end

function Boot:Flush()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  if TauracleCharacter.boot == self.steps then return end
  TauracleCharacter.boot = self.steps
  TauracleCharacter.boots = (tonumber(TauracleCharacter.boots) or 0) + 1
end

function Boot.DataLine(data, kb)
  if type(data) ~= "table" then return "missing:Tauracle_Data" end
  return string.format(
    "Tauracle_Data kb=%s ms=%s",
    kb and string.format("%.0f", kb) or "?",
    data.loadMs and string.format("%.1f", data.loadMs) or "?"
  )
end

ns.Boot = Boot
ns.Boot:Step("Core\\Boot.lua")
