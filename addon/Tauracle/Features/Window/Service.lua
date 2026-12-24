local _, ns = ...

local api = ns.ClientApi

local Window = { tab = "now", reports = {}, logKind = "all", extra = { now = {}, tools = {} } }

function Window:Extend(tab, fn)
  local list = self.extra[tab]
  if not list then error("Tauracle: the " .. tostring(tab) .. " tab takes no extra sections", 2) end
  list[#list + 1] = fn
end

local function extraSections(self, tab)
  local out = {}
  for _, fn in ipairs(self.extra[tab] or {}) do
    for _, s in ipairs(fn() or {}) do
      out[#out + 1] = s
    end
  end
  return out
end

local STEP_LIST = 4

local function routeNow()
  local route = ns.Facade.Route
  local views = route and route:Ahead(STEP_LIST) or {}
  local upcoming = {}
  for i = 2, #views do
    upcoming[#upcoming + 1] = views[i]
  end
  return views[1], upcoming, route and route:Loading()
end

local function nodeCounts()
  local counts, map = {}, api.PlayerMapId()
  if not (map and ns.Facade.Gathering and ns.Sources) then return counts, map end
  for _, node in ipairs(ns.Facade.Gathering:NodesOn(map)) do
    counts[node.kind] = (counts[node.kind] or 0) + 1
  end
  return counts, map
end

local BUILD = {
  now = function(self)
    local current, upcoming, loading = routeNow()
    return ns.WindowModels.Now({
      report = self.reports.now,
      notices = ns.Notices:Recent(),
      clock = api.Clock,
      current = current,
      upcoming = upcoming,
      loading = loading,
      extra = extraSections(self, "now"),
    })
  end,
  training = function(self)
    local training, talents = ns.Facade.Training, ns.Facade.Talents
    return ns.WindowModels.Training(
      training and training:Extras() or {},
      talents and talents:PlanLines(8) or {},
      api.UnspentTalentPoints and api.UnspentTalentPoints() or 0,
      talents and talents.SpendAction and talents:SpendAction(),
      training and training:List(nil, self.trainingFilter),
      ns.TrainingSpellbook and ns.TrainingSpellbook.Read()
    )
  end,
  gear = function()
    local check = ns.GearCheck or {}
    return ns.WindowModels.Gear(check.last, check.running, api.Clock, ns.Features:IsOn("gearAutoCheck"))
  end,
  quests = function(self)
    local quests = ns.Facade.Quests
    local triage = quests and ns.Sources and quests:Triage() or {}
    self.waitingItems = triage.waiting == true
    local log = quests and quests.LogView and quests:LogView(triage) or { view = "next", groups = {}, abandonOn = true }
    return ns.WindowModels.Quests(
      self.reports.quests,
      log,
      quests and quests.AbandonAction and quests:AbandonAction(triage),
      {
        pick = function(view) quests:SetView(view) end,
        toggle = function(view, key) quests:ToggleGroup(view, key) end,
        reset = function() quests:ResetView() end,
      }
    )
  end,
  gathering = function()
    local counts, map = nodeCounts()
    local skills = {
      mining = api.GatheringSkill("mining"),
      herbalism = api.GatheringSkill("herbalism"),
      fishing = api.GatheringSkill("fishing"),
    }
    return ns.WindowModels.Gathering(skills, counts, map and api.MapName(map))
  end,
  log = function(self)
    local store = ns.Journal.store
    return ns.WindowModels.Log(store and store.entries or {}, self.logKind, api.Clock)
  end,
  tools = function(self)
    local sources = {}
    for _, id in ipairs(ns.Sources and ns.Sources.order or {}) do
      sources[#sources + 1] = { id = id, status = ns.Sources:Status(id) }
    end
    local spots
    if ns.QuestSpots and ns.QuestShare then
      local own, caves = ns.QuestSpots:Counts()
      local shared, agreed = ns.QuestShare:Counts()
      spots = { own = own, caves = caves, shared = shared, agreed = agreed }
    end
    local sections = ns.WindowModels.Tools(self.reports.tools, sources, spots)
    for _, s in ipairs(extraSections(self, "tools")) do
      table.insert(sections, #sections, s)
    end
    return sections
  end,
}

function Window:Model(tab)
  local build = BUILD[tab]
  return build and build(self) or {}
end

local function draw(self)
  if self.tab == "now" then ns.Notices:MarkRead() end
  local view = ns.WindowView
  if view then view:Show(self.tab, self:Model(self.tab)) end
end

function Window:Open(tab)
  self.tab = tab or self.tab
  self.open = true
  draw(self)
end

function Window:Hide()
  self.open = false
  if ns.WindowView then ns.WindowView:Hide() end
end

function Window:Closed() self.open = false end

function Window:Toggle()
  if self.open then return self:Hide() end
  self:Open(ns.Notices:Unread() > 0 and "now" or nil)
end

function Window:Refresh()
  local view = ns.WindowView
  if self.open and not (view and view.Typing and view:Typing()) then draw(self) end
end

function Window:Report(tab, title, lines)
  self.reports[tab] = { title = title, lines = lines }
  self:Open(tab)
end

function Window:Run(action, input)
  if action.run then
    action.run(input)
    return self:Refresh()
  end
  local words = { action.command }
  for _, w in ipairs(action.args or {}) do
    words[#words + 1] = w
  end
  if input and input ~= "" then words[#words + 1] = input end
  ns.Commands.Run(table.concat(words, " "))
end

--- The Training tab's search text: the spell list keeps the spells whose name holds it.
function Window:SetTrainingFilter(text)
  self.trainingFilter = text
  self:Refresh()
end

--- The Log tab's kind filter ("all" for every kind).
function Window:ShowKind(kind)
  self.logKind = kind
  self:Refresh()
end

ns.Notices:OnChange(function()
  if Window.tab == "now" or Window.tab == "gear" then Window:Refresh() end
end)
local queueItems = api.Coalesced(0.5, function() Window:Refresh() end)
ns.Events:On("GET_ITEM_INFO_RECEIVED", function()
  if Window.tab == "quests" and Window.waitingItems then queueItems() end
end)
for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }) do
  ns.Events:On(event, function()
    if Window.tab == "quests" then Window:Refresh() end
  end)
end
local queueQuests = api.Coalesced(2, function()
  if Window.tab == "quests" then Window:Refresh() end
end)
for _, event in ipairs({ "QUEST_LOG_UPDATE", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA" }) do
  ns.Events:On(event, function()
    if Window.tab == "quests" and Window.open then queueQuests() end
  end)
end
ns.Events:On("PLAYER_LOGIN", function()
  local route = ns.Facade.Route
  if route then route:OnStep(function()
    if Window.tab == "now" then Window:Refresh() end
  end) end
end)

ns.Facade:Register("Window", Window)
ns.Boot:Step("Features\\Window\\Service.lua")
