-- Quest automation, as RestedXP's (the player's choice, Q6): accepts offered quests, hands in completable ones,
-- takes the reward when there is no choice, and in gossip or the quest greeting picks a finished quest, else an
-- available one. A reward choice and every gossip option stay the player's. Holding Ctrl skips it; switch:
-- questAutomation. Each action is journalled as `auto`.
local _, ns = ...

local api = ns.ClientApi

local Automation = {}

local function on() return ns.Features:IsOn("questAutomation") and not api.ModifierHeld() end

local function done(action, subject)
  ns.Journal:Append("auto", tostring(subject or action), { action = action })
end

--- Picks the first finished quest, else the first available one; returns true when it picked.
local function pick(active, available, turnIn, accept, key)
  for _, q in ipairs(active) do
    if q.complete then
      turnIn(q[key])
      done("turnin", q[key])
      return true
    end
  end
  local q = available[1]
  if q then
    accept(q[key])
    done("pick", q[key])
    return true
  end
  return false
end

ns.Events:On("QUEST_DETAIL", function()
  if not on() then return end
  api.AcceptQuest()
  done("accept")
end)

ns.Events:On("QUEST_PROGRESS", function()
  if not on() or not api.QuestCompletable() then return end
  api.CompleteQuest()
  done("complete")
end)

ns.Events:On("QUEST_COMPLETE", function()
  local choices = api.QuestChoices()
  if not on() or choices > 1 then return end
  api.TakeReward(choices == 1 and 1 or nil)
  done("reward")
end)

ns.Events:On("GOSSIP_SHOW", function()
  if not on() then return end
  local active, available = api.GossipQuests()
  pick(active, available, api.SelectGossipActiveQuest, api.SelectGossipAvailableQuest, "id")
end)

ns.Events:On("QUEST_GREETING", function()
  if not on() then return end
  local active, available = api.GreetingQuests()
  pick(active, available, api.SelectActiveQuest, api.SelectAvailableQuest, "index")
end)

ns.Facade:Register("Automation", Automation)
ns.Boot:Step("Features\\Automation\\Service.lua")
