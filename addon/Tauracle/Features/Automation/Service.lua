-- Quest automation, as RestedXP's and Questie's (the player's choice, Q6): accepts offered quests, hands in completable
-- ones, takes the reward when there is no choice, and in gossip or the quest greeting picks a finished quest, else an
-- available one. In Level fast it accepts only the quests of the route's current and next step (D21, RestedXP's
-- RXPGuides.lua 300-307); in Complete everything, every quest. Escorts and Questie's deny lists (NPCs that must not be
-- automated, quests not to accept or hand in) are always left to the player. A reward choice stays the player's.
-- Holding Ctrl skips it, and after a Ctrl skip it stays off until the quest and gossip windows close (Questie's latch).
-- Switch: questAutomation. Each action is journalled as `auto` with its action.
-- A job another loaded addon already does stays off here (D22), and its option's status line names that addon:
-- EnhanceQoL's sellAllJunk covers junk selling; DialogueUI's AutoCompleteQuest covers the hand-in and reward
-- steps, and its AutoSelectGossip the gossip and greeting picks and lone gossip options. Read at PLAYER_LOGIN.
local _, ns = ...

local api = ns.ClientApi

local Automation = { doneBy = {}, latched = false }

local OVERLAPS = {
  { job = "sellJunk", option = "sellJunk", addon = "EnhanceQoL", setting = "sellAllJunk", status = "EnhanceQoL already sells junk" },
  { job = "handIn", option = "questAutomation", addon = "DialogueUI", setting = "AutoCompleteQuest", status = "DialogueUI already completes quests" },
  { job = "gossip", option = "questAutomation", addon = "DialogueUI", setting = "AutoSelectGossip", status = "DialogueUI already picks gossip" },
  { job = "skipGossip", option = "routeGossip", addon = "DialogueUI", setting = "AutoSelectGossip", status = "DialogueUI already picks lone gossip options" },
}
local JOB_OPTION = {
  accept = "questAutomation", handIn = "questAutomation", gossip = "questAutomation", sellJunk = "sellJunk",
  fly = "routeFlight", hearth = "routeHearth", gossipOption = "routeGossip", skipGossip = "routeGossip",
}
-- The jobs done in quest and gossip windows, which a Ctrl skip latches off.
local WINDOW_JOBS = { accept = true, handIn = true, gossip = true }
-- QuestieDB.questTagIds.ESCORT (installed Questie Database/QuestieDB.lua).
local ESCORT_TAG = 84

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
  for _, option in ipairs({ "questAutomation", "sellJunk", "routeGossip" }) do ns.Settings:SetStatus(option, statuses[option]) end
  if any then ns.Journal:Append("overlap", "automation", doneBy) end
end

--- Whether Tauracle does a job now: its switch is on and no other addon does it.
function Automation:Allowed(job)
  return ns.Features:IsOn(JOB_OPTION[job]) and self.doneBy[job] == nil
end

--- Whether to do a job at this moment: allowed, Ctrl not held and, for window jobs, not latched by a Ctrl skip.
function Automation:On(job)
  if not self:Allowed(job) then return false end
  if api.ModifierHeld() then
    if WINDOW_JOBS[job] then self.latched = true end
    return false
  end
  return not (WINDOW_JOBS[job] and self.latched)
end

--- Journals a performed action as `auto` (subject: the quest, node, option or count it acted on).
function Automation:Done(action, subject)
  ns.Journal:Append("auto", tostring(subject or action), { action = action })
end

local function policy()
  local deny = ns.QuestiePolicy and ns.QuestiePolicy.autoDeny
  return deny or {}
end

-- Whether the NPC behind `unit` may be automated: not on Questie's NPC deny list, and its GUID readable.
local function allowedNpc(unit)
  local npcId, secret = api.TalkingNpcId(unit)
  if secret then return false end
  return not (npcId and (policy().npcs or {})[npcId])
end

--- Whether quest `questId` may be accepted for the player: never an escort or a quest on Questie's accept deny
--- list; in Complete everything any other quest; in Level fast only a quest the route's current or next step
--- accepts (nothing when there is no route step). An unknown id passes only in Complete everything.
function Automation:MayAccept(questId)
  if questId and ((policy().accept or {})[questId] or (ns.Facade.Quests and ns.Facade.Quests:Tag(questId) == ESCORT_TAG)) then
    return false
  end
  if ns.Plan:Mode() == "complete" then return true end
  if not questId then return false end
  if not ns.Facade.Route then return false end
  local window, ctx = ns.Facade.Route:Window()
  for _, item in ipairs(window or {}) do
    for _, element in ipairs(item.step.elements) do
      if element.kind == "accept" and element.questId == questId and ns.RouteFilter.Applies(element.filter, ctx) then return true end
    end
  end
  return false
end

local function mayTurnIn(questId) return not (questId and (policy().turnIn or {})[questId]) end

--- Picks the first finished quest, else the first available one the player may accept; true when it picked.
local function pick(active, available, turnIn, accept, key)
  for _, q in ipairs(active) do
    if q.complete and mayTurnIn(q.id) then
      turnIn(q[key])
      Automation:Done("turnin", q.id or q[key])
      return true
    end
  end
  for _, q in ipairs(available) do
    if Automation:MayAccept(q.id) then
      accept(q[key])
      Automation:Done("pick", q.id or q[key])
      return true
    end
  end
  return false
end

-- The latch opens once the quest and gossip windows have stayed closed for a moment (between two dialogs of one
-- NPC every window is briefly closed; Questie's AutoQuesting waits 0.5 s for the same reason).
local function unlatchSoon()
  if not Automation.latched then return end
  api.After(0.5, function()
    if not api.QuestWindowsOpen() then Automation.latched = false end
  end)
end

ns.Events:On("PLAYER_LOGIN", function() Automation:ReadOverlaps() end)

ns.Events:On("QUEST_DETAIL", function()
  if not Automation:On("accept") or not allowedNpc("questnpc") then return end
  local questId = api.QuestId()
  if not Automation:MayAccept(questId ~= 0 and questId or nil) then return end
  api.AcceptQuest()
  Automation:Done("accept", questId)
end)

ns.Events:On("QUEST_PROGRESS", function()
  if not Automation:On("handIn") or not api.QuestCompletable() or not allowedNpc("questnpc") or not mayTurnIn(api.QuestId()) then return end
  api.CompleteQuest()
  Automation:Done("complete", api.QuestId())
end)

ns.Events:On("QUEST_COMPLETE", function()
  local choices = api.QuestChoices()
  if not Automation:On("handIn") or choices > 1 or not allowedNpc("questnpc") or not mayTurnIn(api.QuestId()) then return end
  api.TakeReward(choices == 1 and 1 or nil)
  Automation:Done("reward", api.QuestId())
end)

ns.Events:On("GOSSIP_SHOW", function()
  local picked = false
  if Automation:On("gossip") and allowedNpc("npc") then
    local active, available = api.GossipQuests()
    picked = pick(active, available, api.SelectGossipActiveQuest, api.SelectGossipAvailableQuest, "id")
  end
  if not picked and Automation.RouteGossip then Automation:RouteGossip() end
end)

ns.Events:On("QUEST_GREETING", function()
  if not Automation:On("gossip") or not allowedNpc("npc") then return end
  local active, available = api.GreetingQuests()
  pick(active, available, api.SelectActiveQuest, api.SelectAvailableQuest, "index")
end)

ns.Events:On("GOSSIP_CLOSED", unlatchSoon)
ns.Events:On("QUEST_FINISHED", unlatchSoon)

ns.Events:On("MERCHANT_SHOW", function()
  if not Automation:On("sellJunk") then return end
  local count = api.JunkCount()
  if count > 0 and api.SellJunk() then Automation:Done("sell", count) end
end)

ns.Facade:Register("Automation", Automation)
ns.Boot:Step("Features\\Automation\\Service.lua")
