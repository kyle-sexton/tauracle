local _, ns = ...

local api = ns.ClientApi

local Automation = { doneBy = {}, latched = false }

local OVERLAPS = {
  {
    job = "sellJunk",
    option = "sellJunk",
    addon = "EnhanceQoL",
    setting = "sellAllJunk",
    status = "EnhanceQoL already sells junk",
  },
  {
    job = "handIn",
    option = "questAutomation",
    addon = "DialogueUI",
    setting = "AutoCompleteQuest",
    status = "DialogueUI already completes quests",
  },
  {
    job = "gossip",
    option = "questAutomation",
    addon = "DialogueUI",
    setting = "AutoSelectGossip",
    status = "DialogueUI already picks gossip",
  },
  {
    job = "skipGossip",
    option = "routeGossip",
    addon = "DialogueUI",
    setting = "AutoSelectGossip",
    status = "DialogueUI already picks lone gossip options",
  },
}
local JOB_OPTION = {
  accept = "questAutomation",
  handIn = "questAutomation",
  gossip = "questAutomation",
  sellJunk = "sellJunk",
  fly = "routeFlight",
  hearth = "routeHearth",
  gossipOption = "routeGossip",
  skipGossip = "routeGossip",
}
local WINDOW_JOBS = { accept = true, handIn = true, gossip = true }
local ESCORT_TAG = 84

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
  for _, option in ipairs({ "questAutomation", "sellJunk", "routeGossip" }) do
    ns.Settings:SetStatus(option, statuses[option])
  end
  if any then ns.Journal:Append("overlap", "automation", doneBy) end
end

function Automation:Allowed(job) return ns.Features:IsOn(JOB_OPTION[job]) and self.doneBy[job] == nil end

function Automation:On(job)
  if not self:Allowed(job) then return false end
  if api.ModifierHeld() then
    if WINDOW_JOBS[job] then self.latched = true end
    return false
  end
  return not (WINDOW_JOBS[job] and self.latched)
end

function Automation:Done(action, subject) ns.Journal:Append("auto", tostring(subject or action), { action = action }) end

local function withoutArticle(name) return (string.gsub(name or "", "^[Tt]he ", "")) end

function Automation.SamePlace(a, b) return withoutArticle(a) == withoutArticle(b) end

function Automation.NamesPlace(text, place)
  place = withoutArticle(place)
  if not text or place == "" then return false end
  if string.find(text, place, 1, true) then return true end
  local destination = withoutArticle(string.match(text, " to (.+)$") or string.match(text, " in (.+)$"))
  return destination ~= "" and string.sub(place, 1, #destination) == destination
end

local function policy()
  local deny = ns.QuestiePolicy and ns.QuestiePolicy.autoDeny
  return deny or {}
end

local function allowedNpc(unit)
  local npcId, secret = api.TalkingNpcId(unit)
  if secret then return false end
  return not (npcId and (policy().npcs or {})[npcId])
end

function Automation:MayAccept(questId)
  if
    questId and ((policy().accept or {})[questId] or (ns.Facade.Quests and ns.Facade.Quests:Tag(questId) == ESCORT_TAG))
  then
    return false
  end
  if ns.Plan:Mode() == "complete" then return true end
  if not questId then return false end
  if not ns.Facade.Route then return false end
  local window, ctx = ns.Facade.Route:Window()
  for _, item in ipairs(window or {}) do
    for _, element in ipairs(item.step.elements) do
      if element.kind == "accept" and element.questId == questId and ns.RouteFilter.Applies(element.filter, ctx) then
        return true
      end
    end
  end
  return false
end

local function mayTurnIn(questId) return not (questId and (policy().turnIn or {})[questId]) end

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
  if
    not Automation:On("handIn")
    or not api.QuestCompletable()
    or not allowedNpc("questnpc")
    or not mayTurnIn(api.QuestId())
  then
    return
  end
  api.CompleteQuest()
  Automation:Done("complete", api.QuestId())
end)

ns.Events:On("QUEST_COMPLETE", function()
  local choices = api.QuestChoices()
  if not Automation:On("handIn") or choices > 1 or not allowedNpc("questnpc") or not mayTurnIn(api.QuestId()) then
    return
  end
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
