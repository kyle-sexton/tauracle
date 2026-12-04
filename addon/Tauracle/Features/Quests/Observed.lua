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

ns.QuestObserved = Observed
ns.Boot:Step("Features\\Quests\\Observed.lua")
