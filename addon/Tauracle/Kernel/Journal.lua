local _, ns = ...

local Journal = { version = 1, cap = 500, loggedCap = 2000 }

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

local function loggedSet(self)
  local logged = self.store.logged
  if type(logged) ~= "table" or type(logged.keys) ~= "table" or type(logged.order) ~= "table" then
    logged = { keys = {}, order = {} }
    self.store.logged = logged
  end
  return logged
end

function Journal:Logged(key) return loggedSet(self).keys[key] == true end

function Journal:MarkLogged(key)
  local logged = loggedSet(self)
  if logged.keys[key] then return end
  logged.keys[key] = true
  logged.order[#logged.order + 1] = key
  local excess = #logged.order - self.loggedCap
  if excess > 0 then
    for i = 1, excess do logged.keys[logged.order[i]] = nil end
    for i = 1, #logged.order - excess do logged.order[i] = logged.order[i + excess] end
    for i = #logged.order - excess + 1, #logged.order do logged.order[i] = nil end
  end
end

function Journal:AppendChanged(kind, subject, data, signature)
  if type(self.store.last) ~= "table" then self.store.last = {} end
  if self.store.last[kind] == signature then
    for _, e in ipairs(self.store.entries) do
      if e.kind == kind then return false end
    end
  end
  self.store.last[kind] = signature
  self:Append(kind, subject, data)
  return true
end

if ns.Events then
  ns.Events:On("PLAYER_LOGOUT", function() Journal:Append("session", "logout", { errors = ns.ClientApi.ErrorCount() }) end)
end

ns.Journal = Journal
ns.Boot:Step("Kernel\\Journal.lua")
