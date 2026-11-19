-- The quest log, quest frames and gossip, read only.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.IsQuestCompleted(questId)
  return plain(C_QuestLog.IsQuestFlaggedCompleted(questId)) == true
end

function ClientApi.IsQuestInLog(questId)
  return plain(C_QuestLog.GetLogIndexForQuestID(questId)) ~= nil
end

--- Whether a quest in the log has every objective done (ready to turn in).
function ClientApi.IsQuestComplete(questId)
  if C_QuestLog.IsComplete then return plain(C_QuestLog.IsComplete(questId)) == true end
  if IsQuestComplete then return plain(IsQuestComplete(questId)) == true end
  return false
end

--- Whether objective `index` of a quest in the log is finished.
function ClientApi.QuestObjectiveDone(questId, index)
  local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questId)
  local objective = objectives and objectives[index]
  return objective ~= nil and plain(objective.finished) == true
end

--- Objective `index` of a quest in the log: its text, how many are done and how many it needs; nil when unknown.
function ClientApi.QuestObjectiveProgress(questId, index)
  local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questId)
  local o = objectives and objectives[index]
  if not o then return nil end
  return plain(o.text), plain(o.numFulfilled), plain(o.numRequired)
end

--- The ids of the quests in the player's log, headers left out.
function ClientApi.QuestLogIds()
  local ids = {}
  local count = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or GetNumQuestLogEntries()
  for i = 1, plain(count) or 0 do
    local questId, isHeader
    if C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      questId, isHeader = info and info.questID, info and info.isHeader
    else
      local _, _, _, header, _, _, _, id = GetQuestLogTitle(i)
      questId, isHeader = id, header
    end
    questId = plain(questId)
    if questId and questId ~= 0 and not isHeader then ids[#ids + 1] = questId end
  end
  return ids
end

function ClientApi.QuestCompletable() return IsQuestCompletable() == true end

function ClientApi.QuestChoices() return plain(GetNumQuestChoices()) or 0 end

--- The quests in an open gossip: active { id, complete } and available { id }.
function ClientApi.GossipQuests()
  local active, available = {}, {}
  for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
    active[#active + 1] = { id = plain(q.questID), complete = plain(q.isComplete) == true }
  end
  for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do available[#available + 1] = { id = plain(q.questID) } end
  return active, available
end

--- The quests in an open quest greeting (older NPCs): active { index, complete } and available { index }.
function ClientApi.GreetingQuests()
  local active, available = {}, {}
  for i = 1, plain(GetNumActiveQuests()) or 0 do
    local _, complete = GetActiveTitle(i)
    active[#active + 1] = { index = i, complete = plain(complete) == true }
  end
  for i = 1, plain(GetNumAvailableQuests()) or 0 do available[#available + 1] = { index = i } end
  return active, available
end

function ClientApi.QuestChoiceLinks()
  local links = {}
  for i = 1, GetNumQuestChoices() do links[i] = GetQuestItemLink("choice", i) end
  return links
end

function ClientApi.QuestId() return GetQuestID() end

--- The game's tag id for a quest (1 elite, 41 PvP, 62 raid, 81 dungeon, ...), or nil when it has none or no data yet.
function ClientApi.QuestTagId(questId)
  local info = C_QuestLog.GetQuestTagInfo and C_QuestLog.GetQuestTagInfo(questId)
  return info and plain(info.tagID) or nil
end

--- The level offset below the player's within which a quest is still green, not grey (Questie's
--- QuestieCompat.GetQuestGreenRange: C_QuestLog.GetTrivialRange on Forever, else GetQuestGreenRange).
function ClientApi.QuestGreenRange()
  if C_QuestLog.GetTrivialRange then return plain(C_QuestLog.GetTrivialRange()) end
  if GetQuestGreenRange then return plain(GetQuestGreenRange()) end
  return nil
end

function ClientApi.MaxLevel() return plain(GetMaxPlayerLevel()) end

--- The money a quest rewards, in copper, as the game knows it (Questie's QuestXP.GetQuestRewardMoney reads the same
--- call); 0 when the game has no data for it yet.
function ClientApi.QuestRewardMoney(questId)
  return GetQuestLogRewardMoney and plain(GetQuestLogRewardMoney(questId)) or 0
end

--- Copper as the game writes money, with coin icons.
function ClientApi.MoneyText(copper) return GetCoinTextureString(copper) end

ns.Boot:Step("Core\\ClientApi\\Quests.lua")
