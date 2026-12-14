local _, ns = ...

-- `kept`: kinds kept past `cap` up to their own count (the route audit replays progression from every route step, mark
-- move, skip, level-up, quest log change, automation and turn-in's experience), so other entries never push them out;
-- every other kind shares `cap`. Basis: judgment (a level-60 run's route steps and turn-ins).
local Journal = { version = 1, cap = 500, loggedCap = 2000, kept = { ["route-step"] = 3000, ["route-mark"] = 3000,
  ["route-skip"] = 1000, ["level-up"] = 100, ["quest-log"] = 3000, ["quest-xp"] = 3000, ["auto"] = 3000, ["death"] = 50, ["blocked-action"] = 50,
  ["kill-xp"] = 3000, ["flight"] = 300, ["bars"] = 5, ["bar-layout-preview"] = 5, ["macro-branch"] = 5 } }

function Journal:Init()
  if type(TauracleJournal) ~= "table" or TauracleJournal.version ~= self.version then
    TauracleJournal = { version = self.version, entries = {} }
  end
  self.store = TauracleJournal
end

function Journal:Append(kind, subject, data)
  local entries = self.store.entries
  entries[#entries + 1] = { time = ns.ClientApi.Now(), kind = kind, subject = subject, data = data }
  if #entries <= self.cap then return end
  -- Counted per class (a kept kind, or every other kind together); the oldest past each class's cap go.
  local kept, counts = self.kept, {}
  for _, e in ipairs(entries) do
    local class = kept[e.kind] and e.kind or ""
    counts[class] = (counts[class] or 0) + 1
  end
  local excess, any = {}, false
  for class, n in pairs(counts) do
    local over = n - (class == "" and self.cap or kept[class])
    if over > 0 then excess[class], any = over, true end
  end
  if not any then return end
  local j = 0
  for i = 1, #entries do
    local e = entries[i]
    local class = kept[e.kind] and e.kind or ""
    if (excess[class] or 0) > 0 then
      excess[class] = excess[class] - 1
    else
      j = j + 1
      entries[j] = e
    end
  end
  for i = #entries, j + 1, -1 do entries[i] = nil end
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
