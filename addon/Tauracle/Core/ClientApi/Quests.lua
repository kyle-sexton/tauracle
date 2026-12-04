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

--- The objectives of a quest in the log, in the game's order: { { fulfilled, required, finished, type, text } }
--- (type "item", "monster", "object", "event", ...; text with the progress in it, as the quest log shows it); {} when
--- unknown.
function ClientApi.QuestObjectives(questId)
  local out = {}
  for i, o in ipairs((C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questId)) or {}) do
    out[i] = { fulfilled = plain(o.numFulfilled) or 0, required = plain(o.numRequired) or 0, finished = plain(o.finished) == true,
      type = plain(o.type), text = plain(o.text) }
  end
  return out
end

--- The game's map point for a quest in the log on map `uiMapId` ({ uiMapId, x, y }, x and y 0..1), from
--- C_QuestLog.GetQuestsOnMap as installed QuestieTrace records it on Forever; nil when the quest has no point there or
--- this client lacks the call.
function ClientApi.QuestPoi(questId, uiMapId)
  if not uiMapId or type(C_QuestLog.GetQuestsOnMap) ~= "function" then return nil end
  for _, row in ipairs(C_QuestLog.GetQuestsOnMap(uiMapId) or {}) do
    if plain(row.questID) == questId then
      local x, y = plain(row.x), plain(row.y)
      if x and y then return { uiMapId = uiMapId, x = x, y = y } end
    end
  end
  return nil
end

--- `type()` of each quest map and objective function a Forever client may or may not have, in a fixed order:
--- { { name, type } }. Reads each name only, calls none.
function ClientApi.QuestApiTypes()
  local log = C_QuestLog or {}
  return {
    { "C_QuestLog.GetQuestsOnMap", type(log.GetQuestsOnMap) },
    { "C_QuestLog.GetNextWaypoint", type(log.GetNextWaypoint) },
    { "C_QuestLog.GetDistanceSqToQuest", type(log.GetDistanceSqToQuest) },
    { "C_QuestLog.GetMapForQuestPOIs", type(log.GetMapForQuestPOIs) },
    { "QuestPOIGetIconInfo", type(QuestPOIGetIconInfo) },
    { "GetQuestPOIBlobCount", type(GetQuestPOIBlobCount) },
    { "GetQuestLogLeaderBoard", type(GetQuestLogLeaderBoard) },
  }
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

--- The quests in the player's log, headers left out: { { id, title, level, complete, failed } } in log order.
--- GetQuestLogTitle's sixth value is 1 for complete and -1 for failed where C_QuestLog.GetInfo is missing.
function ClientApi.QuestLogEntries()
  local out = {}
  local count = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or GetNumQuestLogEntries()
  for i = 1, plain(count) or 0 do
    local entry
    if C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      local id = info and plain(info.questID)
      if id and id ~= 0 and not plain(info.isHeader) then
        entry = { id = id, title = plain(info.title), level = plain(info.level), complete = ClientApi.IsQuestComplete(id),
          failed = C_QuestLog.IsFailed ~= nil and plain(C_QuestLog.IsFailed(id)) == true }
      end
    else
      local title, level, _, header, _, state, _, id = GetQuestLogTitle(i)
      id, state = plain(id), plain(state)
      if id and id ~= 0 and not plain(header) then
        entry = { id = id, title = plain(title), level = plain(level), complete = state == 1, failed = state == -1 }
      end
    end
    out[#out + 1] = entry
  end
  return out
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

--- The quests in an open quest greeting (older NPCs): active { index, complete, id? } and available { index, id? }.
--- The id comes from GetActiveQuestID and from GetAvailableQuestInfo's fifth value, as installed Questie's
--- QuestieCompat.GetQuestGreetingQuestID reads it on Forever; nil where the client gives none.
function ClientApi.GreetingQuests()
  local active, available = {}, {}
  local function id(value)
    value = plain(value)
    return (value and value > 0) and value or nil
  end
  for i = 1, plain(GetNumActiveQuests()) or 0 do
    local _, complete = GetActiveTitle(i)
    active[#active + 1] = { index = i, complete = plain(complete) == true, id = GetActiveQuestID and id(GetActiveQuestID(i)) }
  end
  for i = 1, plain(GetNumAvailableQuests()) or 0 do
    available[#available + 1] = { index = i, id = GetAvailableQuestInfo and id((select(5, GetAvailableQuestInfo(i)))) }
  end
  return active, available
end

--- The options of an open gossip, in order: { id = gossipOptionID, order = orderIndex, name, kind? }, kind "taxi"
--- or "binder" from the option's type, else its icon (the icons installed RXPGuides' SelectGossipType matches).
local OPTION_ICON = { [132057] = "taxi", [132052] = "binder", [136458] = "binder" }

function ClientApi.GossipOptions()
  local out = {}
  for _, o in ipairs((C_GossipInfo.GetOptions and C_GossipInfo.GetOptions()) or {}) do
    local kind = plain(o.type)
    if kind ~= "taxi" and kind ~= "binder" then kind = OPTION_ICON[plain(o.icon) or 0] end
    out[#out + 1] = { id = plain(o.gossipOptionID), order = plain(o.orderIndex), name = plain(o.name), kind = kind }
  end
  return out
end

--- The NPC id of the unit offering the open quest or gossip ("questnpc" or "npc"); nil for a player or no unit.
--- The second value is true when the game hides the GUID (Questie then leaves the window to the player).
function ClientApi.TalkingNpcId(unit)
  local guid = UnitGUID(unit)
  if issecretvalue and issecretvalue(guid) then return nil, true end
  return ClientApi.NpcIdFromGuid(guid), false
end

--- Whether a quest or gossip window is still open.
function ClientApi.QuestWindowsOpen()
  for _, frame in ipairs({ GossipFrame, QuestFrame }) do
    if frame and frame:IsVisible() then return true end
  end
  return false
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

--- Whether the game has loaded a quest's data; true on a client without HaveQuestData.
function ClientApi.QuestDataLoaded(questId)
  if type(HaveQuestData) ~= "function" then return true end
  return plain(HaveQuestData(questId)) == true
end

--- The game's own difficulty of a quest for the player, the Enum.RelativeContentDifficulty name in lower case
--- ("trivial" is grey, then "easy", "fair", "difficult", "impossible"), from
--- C_PlayerInfo.GetContentDifficultyQuestForPlayer, read only once the quest's data is cached, as installed Questie's
--- QuestieCompat.GetQuestDifficulty reads it (uncached quests report Fair whatever they are); nil when this client
--- lacks the call or the enum, or has no data for the quest yet.
function ClientApi.QuestDifficulty(questId)
  local info, names = C_PlayerInfo, Enum and Enum.RelativeContentDifficulty
  if not (questId and questId > 0 and info and type(info.GetContentDifficultyQuestForPlayer) == "function" and type(names) == "table"
    and type(HaveQuestData) == "function" and plain(HaveQuestData(questId)) == true) then
    return nil
  end
  local value = plain(info.GetContentDifficultyQuestForPlayer(questId))
  for name, v in pairs(names) do
    if v == value then return string.lower(name) end
  end
  return nil
end

function ClientApi.MaxLevel() return plain(GetMaxPlayerLevel()) end

--- The money a quest rewards, in copper, as the game knows it (Questie's QuestXP.GetQuestRewardMoney reads the same
--- call); 0 when the game has no data for it yet.
function ClientApi.QuestRewardMoney(questId)
  return GetQuestLogRewardMoney and plain(GetQuestLogRewardMoney(questId)) or 0
end

-- The quest log's selection, as Questie's QuestieCompat.SelectQuestLogEntry and _RestoreQuestLogSelection keep it
-- (QuestieCompat.lua :507-517, :1122-1134): by quest id where C_QuestLog both reads and sets it, else by log index (0:
-- none). Returns the selection now, a function that selects a quest by id and one that puts a saved selection back;
-- nil when this client can do neither.
local function selection()
  if C_QuestLog.GetSelectedQuest and C_QuestLog.SetSelectedQuest then
    return plain(C_QuestLog.GetSelectedQuest()) or 0, function(questId) C_QuestLog.SetSelectedQuest(questId) end,
      function(saved) C_QuestLog.SetSelectedQuest(saved) end
  end
  if not (GetQuestLogSelection and SelectQuestLogEntry) then return nil end
  return plain(GetQuestLogSelection()) or 0, function(questId) SelectQuestLogEntry(plain(C_QuestLog.GetLogIndexForQuestID(questId))) end,
    function(saved) SelectQuestLogEntry(saved) end
end

--- The rewards of a quest in the log: { links = { itemLink } (fixed rewards and choices), missing = the rewards whose
--- item the game has not loaded yet, money = copper }. Read with the quest selected and the selection put back after,
--- passing the quest id as well, as the installed EllesmereUIQuestTracker reads them on Forever
--- (EllesmereUIQuestTracker_Details.lua :42-50); nil when the quest is not in the log or this client lacks the calls.
function ClientApi.QuestLogRewards(questId)
  if not (GetNumQuestLogRewards and GetNumQuestLogChoices and GetQuestLogItemLink) then return nil end
  if not plain(C_QuestLog.GetLogIndexForQuestID(questId)) then return nil end
  local before, choose, restore = selection()
  if not before then return nil end
  choose(questId)
  local out = { links = {}, missing = 0, money = ClientApi.QuestRewardMoney(questId) }
  for _, kind in ipairs({ "reward", "choice" }) do
    local count = kind == "reward" and GetNumQuestLogRewards(questId) or GetNumQuestLogChoices(questId)
    for i = 1, plain(count) or 0 do
      local link = plain(GetQuestLogItemLink(kind, i, questId))
      if link then out.links[#out.links + 1] = link else out.missing = out.missing + 1 end
    end
  end
  restore(before)
  return out
end

--- Copper as the game writes money, with coin icons.
function ClientApi.MoneyText(copper) return GetCoinTextureString(copper) end

ns.Boot:Step("Core\\ClientApi\\Quests.lua")
