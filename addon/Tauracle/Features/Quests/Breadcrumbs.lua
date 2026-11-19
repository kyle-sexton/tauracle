-- The lost-breadcrumb warning, as Questie's BreadcrumbQuests.lua announces it: taking a quest whose breadcrumb quest
-- the player has neither done nor holds closes that breadcrumb, and its experience is lost. Said once in chat per
-- quest; Questie's optional auto-abandon is an acting call and is left out.
local _, ns = ...

local api = ns.ClientApi

local Breadcrumbs = { told = {} }

-- The rules Questie checks a breadcrumb against: one the player could never take is not lost.
local BLOCKING = { blacklist = true, race = true, class = true, exclusive = true }

local function couldTake(quest, fields, who)
  for _, why in ipairs(ns.QuestRules.Why(quest, fields, who)) do
    if BLOCKING[why[1]] then return false end
  end
  return true
end

--- The breadcrumbs of `questId` the player could still have taken: { { id, name } }.
function Breadcrumbs:Missed(questId)
  local rules = ns.Sources:Ask("QuestSource", "Rules", questId)
  local out = {}
  local who = ns.Facade.Quests:Player()
  for _, id in ipairs(rules and rules.value.breadcrumbs or {}) do
    local q = ns.Sources:Ask("QuestSource", "Quest", id)
    local r = ns.Sources:Ask("QuestSource", "Rules", id)
    local quest, fields = q and q.value, r and r.value or {}
    if quest and not who.done(id) and not who.inLog(id) and couldTake(quest, fields, who) then
      out[#out + 1] = { id = id, name = quest.name }
    end
  end
  return out
end

function Breadcrumbs:Accepted(questId)
  if not questId or self.told[questId] or not ns.Features:IsOn("breadcrumbWarning") then return end
  local missed = self:Missed(questId)
  if #missed == 0 then return end
  self.told[questId] = true
  local names = {}
  for i, m in ipairs(missed) do names[i] = m.name end
  local q = ns.Sources:Ask("QuestSource", "Quest", questId)
  ns.Notices:Say(string.format("Tauracle: you took %s before its breadcrumb %s; that breadcrumb's experience is now lost.",
    q and q.value.name or ("quest " .. questId), table.concat(names, " or ")))
  ns.Journal:Append("breadcrumb-lost", "quest:" .. questId, { questId = questId, breadcrumb = missed[1].id })
end

ns.Events:On("QUEST_ACCEPTED", api.Protect("breadcrumb warning", function(a, b)
  -- Forever passes only the quest id (Questie EventHandler.lua); older clients pass the log index first.
  Breadcrumbs:Accepted(tonumber(b) or tonumber(a))
end))

ns.QuestBreadcrumbs = Breadcrumbs
ns.Boot:Step("Features\\Quests\\Breadcrumbs.lua")
