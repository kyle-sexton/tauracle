-- What the game itself says each quest needs, the top source for a quest's objectives: when a quest is in the log
-- and its objective list (type, text, count needed) differs from the stored one, or none is stored, the record is
-- written again. Kept per account in the settings store beside the learned spots (Features/Quests/Spots.lua),
-- 2,000 quests at most, the one seen longest ago dropped. tools/observed.mjs reads it into data/observed/quests.json.
-- Record = { questId, objectives = { { type, text, numRequired } }, poi = { uiMapId, x, y } | nil, seenAt }
local _, ns = ...

local api = ns.ClientApi

local Observed = { CAP = 2000 }

function Observed:Store() return ns.QuestSpots.Stored("observedQuests") end

-- The objective text without the progress the quest log writes into it ("Tough Wolf Meat: 3/8", "3/8 Wolf slain").
local function bare(text)
  if type(text) ~= "string" then return "" end
  text = string.gsub(text, "%d+%s*/%s*%d+", "")
  text = string.gsub(text, "^[%s:]+", "")
  return (string.gsub(text, "[%s:]+$", ""))
end

--- The objectives of a quest in the log as the record keeps them, in the game's order.
function Observed.Objectives(questId)
  local out = {}
  for i, o in ipairs(api.QuestObjectives(questId)) do
    out[i] = { type = o.type, text = bare(o.text), numRequired = o.required }
  end
  return out
end

local function same(a, b)
  if type(a) ~= "table" or #a ~= #b then return false end
  for i, o in ipairs(b) do
    local s = a[i]
    if type(s) ~= "table" or s.type ~= o.type or s.text ~= o.text or s.numRequired ~= o.numRequired then return false end
  end
  return true
end

--- Records each quest in the log whose objective list is new or changed.
function Observed:Scan()
  local store, uiMapId = self:Store(), nil
  for _, questId in ipairs(api.QuestLogIds()) do
    local objectives, old = Observed.Objectives(questId), store[questId]
    if not (type(old) == "table" and same(old.objectives, objectives)) then
      uiMapId = uiMapId or api.PlayerMapId()
      local poi = api.QuestPoi(questId, uiMapId)
      store[questId] = { questId = questId, objectives = objectives, poi = poi, seenAt = api.Now() }
      ns.Journal:Append("quest-observed", tostring(questId), { objectives = #objectives, poi = poi ~= nil, changed = old ~= nil })
    end
  end
  ns.QuestSpots.DropOldest(store, self.CAP, "seenAt")
end

ns.Events:On("QUEST_LOG_UPDATE", api.Protect("quest record", function() Observed:Scan() end))

-- The quest log as it is now, so tools outside the game (tools/questlog.mjs) see what is left to do: replaced in
-- TauracleCharacter.questLog at most once a second, the game writing it at /reload or logout. A change in which
-- quests are in the log is journalled as `quest-log` (added and removed ids, comma-separated).
-- questLog = { at, quests = { { id, title, level, complete, failed, objectives = { { text, done, have, need } } } } }
local QuestLog = { WAIT = 1 }

function QuestLog.Snapshot()
  local quests = {}
  for i, q in ipairs(api.QuestLogEntries()) do
    local objectives = {}
    for j, o in ipairs(api.QuestObjectives(q.id)) do
      objectives[j] = { text = bare(o.text), done = o.finished, have = o.fulfilled, need = o.required }
    end
    quests[i] = { id = q.id, title = q.title, level = q.level, complete = q.complete, failed = q.failed, objectives = objectives }
  end
  return { at = api.Now(), quests = quests }
end

local function idSet(log)
  local set = {}
  for _, q in ipairs(type(log) == "table" and type(log.quests) == "table" and log.quests or {}) do set[q.id] = true end
  return set
end

local function missingFrom(a, b)
  local ids = {}
  for id in pairs(a) do
    if not b[id] then ids[#ids + 1] = id end
  end
  table.sort(ids)
  return table.concat(ids, ",")
end

function QuestLog:Write()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  local before, log = idSet(TauracleCharacter.questLog), QuestLog.Snapshot()
  TauracleCharacter.questLog = log
  self.lastAt = log.at
  local now = idSet(log)
  local added, removed = missingFrom(now, before), missingFrom(before, now)
  if added ~= "" or removed ~= "" then
    ns.Journal:Append("quest-log", tostring(#log.quests), { count = #log.quests, added = added, removed = removed })
  end
end

--- Writes now, or once WAIT seconds after the last write when one was that recent.
function QuestLog:Request()
  if self.pending then return end
  if self.lastAt and api.Now() < self.lastAt + self.WAIT then
    self.pending = true
    api.After(self.WAIT, api.Protect("quest log", function()
      QuestLog.pending = false
      QuestLog:Write()
    end))
    return
  end
  self:Write()
end

for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED",
  "QUEST_TURNED_IN" }) do
  ns.Events:On(event, function() QuestLog:Request() end)
end

ns.QuestLog = QuestLog
ns.QuestObserved = Observed
ns.Boot:Step("Features\\Quests\\Observed.lua")
