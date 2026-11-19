-- Quests slice: the quests the player can pick up on a map, by Questie's eligibility rules (Features/Quests/Rules.lua),
-- and the quests in the log. With no display filters every doable quest is listed, at any level (the completionist view).
-- Port it reads (QuestSource, implemented by Sources/*): QuestsOn(uiMapId) -> QuestInfo[]; Quest(id) -> QuestInfo (with
-- ends, objectives, extraObjectives); Rules(id) -> the rule fields; Xp(id) -> { level, xp }; NpcQuests(npcId).
--   QuestInfo = { id, name, level, requiredLevel, races?, classes?, preQuestSingle?, preQuestGroup?, starts = MapPoint[], ends? = MapPoint[] }
local _, ns = ...

local api = ns.ClientApi

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

local Quests = {}

--- The player as the rules read them (Rules.lua `who`).
function Quests:Player()
  return {
    level = api.PlayerLevel() or 1,
    raceBit = 2 ^ ((api.PlayerRaceId() or 1) - 1), classBit = 2 ^ ((api.PlayerClassId() or 1) - 1),
    faction = api.PlayerFaction(), done = api.IsQuestCompleted, inLog = api.IsQuestInLog,
    skill = function(id) return api.SkillRank(id) end, knows = function(id) return api.KnownSpell(id) end,
    blacklist = ns.QuestiePolicy and ns.QuestiePolicy.blacklist or {},
  }
end

--- The game's quest tag id: Questie's Forever correction first, then the game's own.
function Quests:Tag(id)
  local tags = ns.QuestiePolicy and ns.QuestiePolicy.tags
  return (tags and tags[id]) or (api.QuestTagId and api.QuestTagId(id)) or nil
end

--- The experience a quest gives the player now, or 0 when QuestieDB has no base XP for it.
function Quests:Xp(id, level)
  local row = ask("Xp", id)
  return row and ns.QuestRules.Xp(row.xp, row.level, level or api.PlayerLevel() or 1, api.MaxLevel and api.MaxLevel()) or 0
end

--- Sourced<QuestInfo>[]: the quests on `uiMapId` the player can accept now, in source order; with `filters`
--- (Rules.Shown) only those the map should show.
function Quests:AvailableOn(uiMapId, filters)
  local answer = ns.Sources:Ask("QuestSource", "QuestsOn", uiMapId)
  if not answer then return {} end
  local who = self:Player()
  local out = {}
  for _, q in ipairs(answer.value) do
    local r = ask("Rules", q.id) or {}
    if ns.QuestRules.Doable(q, r, who) and (not filters or ns.QuestRules.Shown(q, r, who, filters, self:Tag(q.id))) then
      out[#out + 1] = { value = q, provenance = answer.provenance, rules = r }
    end
  end
  return out
end

--- Why the player can or cannot take quest `id`: the quest (nil when no source knows it) and the failing rules.
function Quests:Why(id)
  local q = ask("Quest", id)
  if not q then return nil, {} end
  return q, ns.QuestRules.Why(q, ask("Rules", id) or {}, self:Player())
end

--- Sourced<QuestInfo>[]: the quests in the log, ready to turn in, whose finisher stands on `uiMapId`.
function Quests:TurnInsOn(uiMapId)
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    local answer = api.IsQuestComplete(id) and ns.Sources:Ask("QuestSource", "Quest", id)
    local q = answer and answer.value
    for _, p in ipairs(q and q.ends or {}) do
      if p.uiMapId == uiMapId then
        out[#out + 1] = { value = q, provenance = answer.provenance }
        break
      end
    end
  end
  return out
end

-- QuestSource:Quest answers for the log, kept: the data never changes in a session, and the log is re-read on
-- every QUEST_LOG_UPDATE, which fires on each kill.
local logCache = {}

--- Sourced<QuestInfo>[]: the quests in the log not yet complete, each with its objectives (QuestSource:Quest).
function Quests:InLog()
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(id) then
      local answer = logCache[id] or ns.Sources:Ask("QuestSource", "Quest", id)
      logCache[id] = answer
      if answer then out[#out + 1] = { value = answer.value, provenance = answer.provenance } end
    end
  end
  return out
end

ns.Facade:Register("Quests", Quests)
ns.Boot:Step("Features\\Quests\\Service.lua")
