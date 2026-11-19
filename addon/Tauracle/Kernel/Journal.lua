-- Every decision the addon makes and the state behind it, saved per character on /reload or logout.
-- Append-only, schema-versioned, capped; Claude's tools read it from the SavedVariables file.
local _, ns = ...

local Journal = { version = 1, cap = 500 }

function Journal:Init()
  if type(TauracleJournal) ~= "table" or TauracleJournal.version ~= self.version then
    TauracleJournal = { version = self.version, entries = {} }
  end
  self.store = TauracleJournal
end

function Journal:Append(kind, subject, data)
  local entries = self.store.entries
  entries[#entries + 1] = { time = ns.ClientApi.Now(), kind = kind, subject = subject, data = data }
  local excess = #entries - self.cap
  if excess > 0 then
    for i = 1, #entries - excess do entries[i] = entries[i + excess] end
    for i = #entries - excess + 1, #entries do entries[i] = nil end
  end
end

ns.Journal = Journal
ns.Boot:Step("Kernel\\Journal.lua")
