-- Quest lines on a creature's or an object's tooltip, as Questie's Tooltips/Tooltip.lua adds them: each quest in the
-- log the mob is needed for, with the objective's progress and, for a drop, its chance (QuestieDB's drop tables);
-- the quests the NPC starts that the player can take; and the quests in the log it takes back.
local _, ns = ...

local api = ns.ClientApi

local Tooltips = {}

local function progress(questId, index)
  local _, done, needed = api.QuestObjectiveProgress(questId, index)
  if done and needed and needed > 0 then return string.format(" (%d/%d)", done, needed) end
  return ""
end

--- The quest lines for one NPC: { { text, r, g, b } }.
function Tooltips:NpcLines(npcId)
  local lines = {}
  for _, open in ipairs(ns.QuestObjectives:Needing(npcId) or {}) do
    local q, o = open.quest, open.objective
    local text = q.name .. ": " .. ns.QuestObjectives.Text(o) .. progress(q.id, open.index)
    if o.kind == "item" then
      local answer = ns.Sources:Ask("QuestSource", "DropRate", o.id, npcId)
      if answer then text = text .. string.format(", %.1f%% drop", answer.value) end
    end
    lines[#lines + 1] = { text, 1, 0.82, 0 }
  end
  local answer = ns.Sources:Ask("QuestSource", "NpcQuests", npcId)
  local quests = answer and answer.value
  if quests then
    local who = ns.Facade.Quests:Player()
    for _, id in ipairs(quests.starts) do
      local q = ns.Sources:Ask("QuestSource", "Quest", id)
      local rules = ns.Sources:Ask("QuestSource", "Rules", id)
      if q and ns.QuestRules.Doable(q.value, rules and rules.value or {}, who) then
        lines[#lines + 1] = { "Starts " .. ns.QuestRules.LevelTag(q.value.level, ns.Facade.Quests:Tag(id)) .. q.value.name, 1, 1, 0 }
      end
    end
    for _, id in ipairs(quests.ends) do
      if api.IsQuestInLog(id) then
        local q = ns.Sources:Ask("QuestSource", "Quest", id)
        local ready = api.IsQuestComplete(id)
        lines[#lines + 1] = { (ready and "Turn in " or "Takes back ") .. (q and q.value.name or ("quest " .. id)), ready and 0.4 or 0.7, ready and 1 or 0.7, ready and 0.4 or 0.7 }
      end
    end
  end
  return lines
end

--- The quest lines for an object named `title` that an open objective uses.
function Tooltips:ObjectLines(title)
  local lines = {}
  for _, open in ipairs(ns.QuestObjectives:Open()) do
    local o = open.objective
    if o.kind == "object" and o.name == title then
      lines[#lines + 1] = { open.quest.name .. ": " .. ns.QuestObjectives.Text(o) .. progress(open.quest.id, open.index), 1, 0.82, 0 }
    end
  end
  return lines
end

local function add(tooltip, lines)
  if #lines == 0 then return end
  for _, line in ipairs(lines) do tooltip:AddLine(line[1], line[2], line[3], line[4]) end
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
