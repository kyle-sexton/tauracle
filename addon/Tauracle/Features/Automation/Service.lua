-- Quest automation, as RestedXP's (the player's choice, Q6): accepts offered quests, hands in completable ones,
-- takes the reward when there is no choice, and in gossip or the quest greeting picks a finished quest, else an
-- available one. A reward choice and every gossip option stay the player's. Holding Ctrl skips it; switch:
-- questAutomation. Each action is journalled as `auto`.
-- A job another loaded addon already does stays off here (D22), and its option's status line names that addon:
-- EnhanceQoL's sellAllJunk covers junk selling; DialogueUI's AutoCompleteQuest covers the hand-in and reward
-- steps, and its AutoSelectGossip the gossip and greeting picks. Read once the player is in (PLAYER_LOGIN).
local _, ns = ...

local api = ns.ClientApi

local Automation = { doneBy = {} }

local OVERLAPS = {
  { job = "sellJunk", option = "sellJunk", addon = "EnhanceQoL", setting = "sellAllJunk", status = "EnhanceQoL already sells junk" },
  { job = "handIn", option = "questAutomation", addon = "DialogueUI", setting = "AutoCompleteQuest", status = "DialogueUI already completes quests" },
  { job = "gossip", option = "questAutomation", addon = "DialogueUI", setting = "AutoSelectGossip", status = "DialogueUI already picks gossip" },
}
local JOB_OPTION = { accept = "questAutomation", handIn = "questAutomation", gossip = "questAutomation", sellJunk = "sellJunk" }

--- Reads the other addons' switches; journals the jobs left to them as `overlap` (job=addon).
function Automation:ReadOverlaps()
  local others = api.OtherAddonAutomation()
  local doneBy, statuses, any = {}, {}, false
  for _, o in ipairs(OVERLAPS) do
    local theirs = others[o.addon]
    if theirs and theirs[o.setting] then
      doneBy[o.job], any = o.addon, true
      statuses[o.option] = statuses[o.option] and (statuses[o.option] .. "; " .. o.status) or o.status
    end
  end
  self.doneBy = doneBy
  ns.Settings:SetStatus("questAutomation", statuses.questAutomation)
  ns.Settings:SetStatus("sellJunk", statuses.sellJunk)
  if any then ns.Journal:Append("overlap", "automation", doneBy) end
end

--- Whether Tauracle does a job now: its switch is on and no other addon does it.
function Automation:Allowed(job)
  return ns.Features:IsOn(JOB_OPTION[job]) and self.doneBy[job] == nil
end

local function on(job) return Automation:Allowed(job) and not api.ModifierHeld() end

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

ns.Events:On("PLAYER_LOGIN", function() Automation:ReadOverlaps() end)

ns.Events:On("QUEST_DETAIL", function()
  if not on("accept") then return end
  api.AcceptQuest()
  done("accept")
end)

ns.Events:On("QUEST_PROGRESS", function()
  if not on("handIn") or not api.QuestCompletable() then return end
  api.CompleteQuest()
  done("complete")
end)

ns.Events:On("QUEST_COMPLETE", function()
  local choices = api.QuestChoices()
  if not on("handIn") or choices > 1 then return end
  api.TakeReward(choices == 1 and 1 or nil)
  done("reward")
end)

ns.Events:On("GOSSIP_SHOW", function()
  if not on("gossip") then return end
  local active, available = api.GossipQuests()
  pick(active, available, api.SelectGossipActiveQuest, api.SelectGossipAvailableQuest, "id")
end)

ns.Events:On("QUEST_GREETING", function()
  if not on("gossip") then return end
  local active, available = api.GreetingQuests()
  pick(active, available, api.SelectActiveQuest, api.SelectAvailableQuest, "index")
end)

ns.Facade:Register("Automation", Automation)
ns.Boot:Step("Features\\Automation\\Service.lua")
