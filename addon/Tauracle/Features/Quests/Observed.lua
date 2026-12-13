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

-- Whether the game has given a quest's whole objective list. At login it gives each objective before its name or type
-- is loaded; recording that would rewrite every record twice per login (audit finding 11).
local function settled(questId, objectives)
  if not api.QuestDataLoaded(questId) then return false end
  for _, o in ipairs(objectives) do
    if o.text == "" or o.type == nil then return false end
  end
  return true
end

--- Records each quest in the log whose objective list is new or changed, once the game has loaded it.
function Observed:Scan()
  local store, uiMapId = self:Store(), nil
  for _, questId in ipairs(api.QuestLogIds()) do
    local objectives, old = Observed.Objectives(questId), store[questId]
    if settled(questId, objectives) and not (type(old) == "table" and same(old.objectives, objectives)) then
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
local QuestLog = { WAIT = 1, FINISHED_WAIT = 5 }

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

function QuestLog:WriteFinished()
  local ids = api.CompletedQuests()
  if #ids == 0 then return end
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  TauracleCharacter.questsDone = { at = api.Now(), ids = ids }
end

function QuestLog:RequestFinished()
  if self.finishedPending then return end
  self.finishedPending = true
  api.After(self.FINISHED_WAIT, api.Protect("finished quests", function()
    QuestLog.finishedPending = false
    QuestLog:WriteFinished()
  end))
end

for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "QUEST_TURNED_IN" }) do
  ns.Events:On(event, function() QuestLog:RequestFinished() end)
end

-- What each turn-in paid beside what Tauracle predicted (D44), journalled as `quest-xp` { id, level? (the quest's,
-- from its QuestXP row), playerLevel, predicted? (Rules.Xp), actual (QUEST_TURNED_IN's reward) }: the record that confirms
-- or refutes the dungeon multiplier and any other gap.
-- A turn-in that paid nothing (at the level cap, or a quest with no experience) is not recorded.
local function questXp(questId, xpReward)
  questId = tonumber(questId)
  local actual = tonumber(xpReward)
  if not questId or actual == 0 then return end
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Xp", questId)
  local row, playerLevel = answer and answer.value, api.PlayerLevel()
  local data = { id = questId, playerLevel = playerLevel, actual = actual }
  if row and row.level and playerLevel then
    data.level = row.level
    data.predicted = ns.QuestRules.Xp(row.xp, row.level, playerLevel, api.MaxLevel and api.MaxLevel())
  end
  ns.Journal:Append("quest-xp", tostring(questId), data)
end

ns.Events:On("QUEST_TURNED_IN", api.Protect("quest xp", questXp))

ns.QuestLog = QuestLog
ns.QuestObserved = Observed
ns.Boot:Step("Features\\Quests\\Observed.lua")
