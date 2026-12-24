local _, ns = ...

local api = ns.ClientApi

local function ask(port, method, ...)
  local answer = ns.Sources and ns.Sources:Ask(port, method, ...)
  return answer and answer.value
end

local turnedIn, levelUp = {}, nil

local before, beforeFrom = {}, nil
local function prerequisites(q)
  if beforeFrom ~= ns.Sources then
    before, beforeFrom = {}, ns.Sources
  end
  if before[q] == nil and ns.Sources then before[q] = ask("QuestSource", "Prerequisites", q) or false end
  return before[q] or nil
end

local quests = {}
local function questInfo(q)
  if quests[q] == nil then quests[q] = ask("QuestSource", "Quest", q) or false end
  return quests[q] or nil
end

local function questName(q)
  local p = prerequisites(q)
  return p and p.name or ("quest " .. q)
end

local function questing()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  return c.route
end

local function routeTable(name)
  local route = questing()
  route[name] = type(route[name]) == "table" and route[name] or {}
  return route[name]
end

local function abandoned() return routeTable("abandoned") end

local function marks() return routeTable("mark") end

local function redPassed() return routeTable("red") end

local npcs = {}
local function npcInfo(id)
  if npcs[id] == nil then npcs[id] = ask("QuestSource", "Npc", id) or false end
  return npcs[id] or nil
end

local function talkIds(e, info) return info and (e.kind == "accept" and info.starters or info.finishers) or {} end

local LETTER = { Horde = "H", Alliance = "A" }

local function wants(e, i, o)
  if e.item then return o ~= nil and o.kind == "item" and o.id == e.item end
  return not e.objective or e.objective == i
end

local function objectiveDone(log, i) return log[i] and log[i].finished end

local function toFinish(e, ctx, st)
  if e.kind ~= "turnin" or e.skipIfIncomplete or ns.RoutePort.Element(e, ctx, st) ~= "unfinished" then return false end
  for _, o in ipairs(api.QuestObjectives(e.questId)) do
    if not o.finished then return true end
  end
  return false
end

local SKILL_LINES = {
  firstaid = 129,
  blacksmithing = 164,
  leatherworking = 165,
  alchemy = 171,
  herbalism = 182,
  cooking = 185,
  mining = 186,
  tailoring = 197,
  engineering = 202,
  enchanting = 333,
  fishing = 356,
  skinning = 393,
  lockpicking = 633,
}

local loggingIn = false

local function unlisted(q)
  if
    not loggingIn
    or api.IsQuestComplete(q)
    or not api.QuestObjectiveCount
    or (api.QuestObjectiveCount(q) or 0) > 0
  then
    return false
  end
  local info = questInfo(q)
  return info ~= nil and #(info.objectives or {}) > 0
end

local function logUnread()
  if not loggingIn then return false end
  local log = api.QuestLogIds()
  for _, q in ipairs(log) do
    if unlisted(q) then return true end
  end
  return #log == 0
end

local zoneStarts = setmetatable({}, { __mode = "k" })
local function zoneFrom(uiMapId)
  local data = ns.GeneratedAggregate
  local guides = data and data.factions and data.factions[api.PlayerFaction()]
  if not guides then return nil end
  local starts = zoneStarts[guides]
  if not starts then
    starts = {}
    zoneStarts[guides] = starts
    for _, g in ipairs(guides) do
      if g.uiMapId and g.from and (not starts[g.uiMapId] or g.from < starts[g.uiMapId]) then
        starts[g.uiMapId] = g.from
      end
    end
  end
  return starts[uiMapId]
end

local function errand(info)
  return info ~= nil
    and info.objectives ~= nil
    and #info.objectives == 0
    and not info.startItem
    and math.floor((info.special or 0) / 2) % 2 == 0
end

local function handedInAtGiver(info)
  for _, giver in ipairs(info.starters or {}) do
    for _, finisher in ipairs(info.finishers or {}) do
      if giver == finisher then return true end
    end
  end
  return false
end

local function opensWork(self, q, level)
  local opener = questInfo(q)
  if not errand(opener) or not handedInAtGiver(opener) then return false end
  for _, f in ipairs(ask("QuestSource", "Followers", q) or {}) do
    local info = questInfo(f)
    local top = info and tonumber(info.level)
    if
      top
      and top > 0
      and (info.requiredLevel or 0) <= level
      and ns.QuestRules.AllowedFor(info)
      and not self:Done(f)
      and not self:InLog(f)
      and not ns.QuestRules.IsGray(nil, top, level)
    then
      return true
    end
  end
  return false
end

local state = {
  Gray = function(self, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    if ns.QuestRules and ns.QuestRules.IsGray then
      return ns.QuestRules.IsGray(q, level, self:Level()) and not opensWork(self, q, self:Level())
    end
    if not level or level <= 0 then return false end
    return level < self:Level() - ((api.QuestGreenRange and api.QuestGreenRange()) or 5)
  end,
  QuestLevel = function(_, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    return level and level > 0 and level or nil
  end,
  RequiredLevel = function(_, q)
    local info = questInfo(q)
    return info and tonumber(info.requiredLevel)
  end,
  GrayAt = function(self, q, level)
    local info = questInfo(q)
    return ns.QuestRules ~= nil
      and ns.QuestRules.IsGray(nil, info and tonumber(info.level), level)
      and not opensWork(self, q, level)
  end,
  Abandoned = function(_, q) return abandoned()[q] ~= nil end,
  Held = function(_, q) return ns.ThreatHolds and ns.ThreatHolds:Held(q) or nil end,
  HoldKnown = function(_, q) return ns.ThreatHolds == nil or ns.ThreatHolds:Known(q) end,
  CheckHolds = function(_, quests) return ns.ThreatHolds == nil or ns.ThreatHolds:Warm(quests) end,
  HoldLimit = function() return ns.ThreatHolds and ns.ThreatHolds:Limit() or nil end,
  Worth = function(self, q)
    local quests = ns.Facade.Quests
    return quests and quests.Xp and quests:Xp(q, self:Level()) or nil
  end,
  Done = function(_, q) return turnedIn[q] == true or api.IsQuestCompleted(q) end,
  InLog = function(_, q) return not turnedIn[q] and api.IsQuestInLog(q) end,
  Complete = function(_, q) return api.IsQuestComplete(q) end,
  Objective = function(_, q, i) return api.QuestObjectiveDone(q, i) end,
  Objectives = function(_, q)
    if unlisted(q) then return nil end
    return api.QuestObjectiveCount and api.QuestObjectiveCount(q) or nil
  end,
  Fulfilled = function(_, q, i)
    local _, n = api.QuestObjectiveProgress(q, i)
    return n
  end,
  Items = function(_, itemId) return api.ItemCount and api.ItemCount(itemId) or nil end,
  Money = function() return api.Money and api.Money() or nil end,
  Skill = function(_, name)
    local line = SKILL_LINES[name]
    if not line or not api.SkillRank then return nil end
    return api.SkillRank(line) or -1
  end,
  KnowsSpell = function(_, spellId) return api.HasSpell ~= nil and api.HasSpell(spellId) end,
  GroupQuests = function() return ns.Features ~= nil and ns.Features:IsOn("routeGroupQuests") == true end,
  MapId = function() return api.PlayerMapId and api.PlayerMapId() or nil end,
  InArea = function(_, areaId, mapless)
    local name = api.AreaName and api.AreaName(areaId)
    if not name or not (api.ZoneText and api.SubZoneText) then return nil end
    if mapless and api.PlayerMapId() then return false end
    return name == api.ZoneText() or name == api.SubZoneText()
  end,
  Level = function() return math.max(levelUp or 0, api.PlayerLevel() or 1) end,
  Xp = function() return api.PlayerXP() end,
  Bound = function(_, areaId) return api.BoundAt(areaId) end,
  Standing = function(_, factionId) return api.FactionStanding and (api.FactionStanding(factionId)) or nil end,
  Errand = function(_, q) return errand(questInfo(q)) end,
  ZoneFrom = function(_, uiMapId) return zoneFrom(uiMapId) end,
  KnowsFlight = function(_, location) return ns.Flights and ns.Flights:Knows(location) end,
  Waits = function(self, q)
    local p = prerequisites(q)
    if not p then return nil end
    for _, id in ipairs(p.exclusive) do
      if self:Done(id) or self:InLog(id) then return { took = id } end
    end
    for _, id in ipairs(p.group) do
      if not self:Done(id) then return { needs = id } end
    end
    if p.parent and not self:InLog(p.parent) then
      return self:Done(p.parent) and { took = p.parent } or { needs = p.parent }
    end
    if #p.single == 0 then return nil end
    local needs = p.single[1]
    for _, id in ipairs(p.single) do
      if self:Done(id) then return nil end
      if self:InLog(id) then needs = id end
    end
    return { needs = needs }
  end,
}

local Route = {}

local failed = {}

local function setLoggingIn(on) loggingIn = on end

local function setLevelUp(level) levelUp = level end

ns.RouteState = {
  Player = state,
  Ask = ask,
  QuestInfo = questInfo,
  QuestName = questName,
  NpcInfo = npcInfo,
  TalkIds = talkIds,
  LETTER = LETTER,
  Questing = questing,
  Marks = marks,
  RedPassed = redPassed,
  LogUnread = logUnread,
  Abandoned = abandoned,
  TurnedIn = turnedIn,
  Failed = failed,
  SetLoggingIn = setLoggingIn,
  SetLevelUp = setLevelUp,
  Wants = wants,
  ObjectiveDone = objectiveDone,
  ToFinish = toFinish,
}
ns.Facade:Register("Route", Route)
ns.Boot:Step("Features\\Route\\State.lua")
