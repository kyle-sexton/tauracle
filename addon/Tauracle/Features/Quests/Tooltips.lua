local _, ns = ...

local api = ns.ClientApi

local Tooltips = {}

local function progress(questId, index)
  local _, done, needed = api.QuestObjectiveProgress(questId, index)
  if done and needed and needed > 0 then return string.format(" (%d/%d)", done, needed) end
  return ""
end

local function addObjectiveLines(lines, npcId)
  for _, open in ipairs(ns.QuestObjectives:Needing(npcId) or {}) do
    local q, o = open.quest, open.objective
    local text = q.name .. ": " .. ns.QuestObjectives.Text(o) .. progress(q.id, open.index)
    if o.kind == "item" then
      local answer = ns.Sources:Ask("QuestSource", "DropRate", o.id, npcId)
      if answer then text = text .. string.format(", %.1f%% drop", answer.value) end
    end
    lines[#lines + 1] = { text, 1, 0.82, 0 }
  end
end

local function addNpcStarts(lines, starts, who)
  for _, id in ipairs(starts) do
    local q = ns.Sources:Ask("QuestSource", "Quest", id)
    local rules = ns.Sources:Ask("QuestSource", "Rules", id)
    if q and ns.QuestRules.Doable(q.value, rules and rules.value or {}, who) then
      lines[#lines + 1] =
        { "Starts " .. ns.QuestRules.LevelTag(q.value.level, ns.Facade.Quests:Tag(id)) .. q.value.name, 1, 1, 0 }
    end
  end
end

local function addNpcEnds(lines, ends)
  for _, id in ipairs(ends) do
    if api.IsQuestInLog(id) then
      local q = ns.Sources:Ask("QuestSource", "Quest", id)
      local ready = api.IsQuestComplete(id)
      lines[#lines + 1] = {
        (ready and "Turn in " or "Takes back ") .. (q and q.value.name or ("quest " .. id)),
        ready and 0.4 or 0.7,
        ready and 1 or 0.7,
        ready and 0.4 or 0.7,
      }
    end
  end
end

function Tooltips:NpcLines(npcId)
  local lines = {}
  addObjectiveLines(lines, npcId)
  local answer = ns.Sources:Ask("QuestSource", "NpcQuests", npcId)
  local quests = answer and answer.value
  if quests then
    addNpcStarts(lines, quests.starts, ns.Facade.Quests:Player())
    addNpcEnds(lines, quests.ends)
  end
  return lines
end

function Tooltips:ObjectLines(title)
  local lines = {}
  for _, open in ipairs(ns.QuestObjectives:Open()) do
    local o = open.objective
    if o.kind == "object" and o.name == title then
      lines[#lines + 1] =
        { open.quest.name .. ": " .. ns.QuestObjectives.Text(o) .. progress(open.quest.id, open.index), 1, 0.82, 0 }
    end
  end
  return lines
end

local function add(tooltip, lines)
  if #lines == 0 then return end
  for _, line in ipairs(lines) do
    tooltip:AddLine(line[1], line[2], line[3], line[4])
  end
  tooltip:Show()
end

api.OnUnitTooltip(function(tooltip, npcId)
  if ns.Features:IsOn("questTooltips") then add(tooltip, Tooltips:NpcLines(npcId)) end
end)
api.OnObjectTooltip(function(tooltip, title)
  if ns.Features:IsOn("questTooltips") then add(tooltip, Tooltips:ObjectLines(title)) end
end)

ns.QuestTooltips = Tooltips
ns.Boot:Step("Features\\Quests\\Tooltips.lua")
