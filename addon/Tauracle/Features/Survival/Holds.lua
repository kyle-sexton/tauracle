local _, ns = ...

local api = ns.ClientApi

local Holds =
  { assessed = {}, easy = {}, kills = {}, unread = {}, spawns = {}, journaled = {}, queue = {}, broken = {} }

Holds.FRAME_MS = 8

local KILL = { item = true, creature = true, killcredit = true }
local NEEDS_EVENT = 2

local function overrides()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.threatOverride = type(c.route.threatOverride) == "table" and c.route.threatOverride or {}
  return c.route.threatOverride
end

local function dropRates(q, o)
  if o.kind ~= "item" or (ns.Threat and ns.Threat.ZONE_DROPS[q]) then return nil end
  local rates
  for i, npcId in ipairs(o.npcs) do
    local answer = ns.Sources:Ask("QuestSource", "DropRate", o.id, npcId)
    if answer and answer.value then
      rates = rates or {}
      rates[i] = answer.value
    end
  end
  return rates
end

function Holds.Guides()
  local aggregate = ns.GeneratedAggregate
  return ns.GeneratedRoute and ns.GeneratedRoute.guides,
    aggregate and aggregate.factions and aggregate.factions[api.PlayerFaction()]
end

local arrows = {}

local function readArrows()
  local route, aggregate = Holds.Guides()
  if arrows.route ~= route or arrows.aggregate ~= aggregate then
    arrows = { route = route, aggregate = aggregate }
    Holds:Forget()
    for _, guides in pairs({ route = route, aggregate = aggregate }) do
      for _, guide in ipairs(guides) do
        for _, step in ipairs(guide.steps or {}) do
          for _, e in ipairs(step.point and step.elements or {}) do
            if e.kind == "complete" and e.questId then
              arrows[e.questId] = arrows[e.questId] or {}
              table.insert(arrows[e.questId], { point = step.point, objective = e.objective, item = e.item })
            end
          end
        end
      end
    end
  end
end

local function arrowsFor(q, i, o)
  local out, seen = {}, {}
  for _, s in ipairs(arrows[q] or {}) do
    local wanted = (s.item and o.kind == "item" and o.id == s.item)
      or (not s.item and (not s.objective or s.objective == i))
    local p = wanted and ns.RoutePort and ns.RoutePort.MapPoint(s.point, api.MapPosFromWorld)
    local key = p and string.format("%d:%.3f:%.3f", p.uiMapId, p.x, p.y)
    if key and not seen[key] then
      seen[key] = true
      out[#out + 1] = { uiMapId = p.uiMapId, x = p.x, y = p.y }
    end
  end
  return out
end

local function questInfo(q)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
  return answer and answer.value
end

function Holds.Places(o)
  if o.kind == "object" then return o.points or {} end
  local out = {}
  if o.kind ~= "item" or (o.npcs and #o.npcs > 0) then return out end
  for _, row in ipairs(o.objects or {}) do
    for _, p in ipairs(row.points or {}) do
      out[#out + 1] = p
    end
  end
  return out
end

local function killObjectives(self, q)
  if self.kills[q] then return self.kills[q] end
  local info = questInfo(q)
  self.unread[q] = not info or nil
  if not info then return {} end
  local kills = {}
  if math.floor((info.special or 0) / NEEDS_EVENT) % 2 == 0 then
    for i, o in ipairs(info.objectives or {}) do
      if KILL[o.kind] and o.npcs and #o.npcs > 0 then
        kills[#kills + 1] = { index = i, need = o.required or o.count }
      elseif #Holds.Places(o) > 0 then
        kills[#kills + 1] = { index = i, need = o.required or o.count, places = true }
      end
    end
  end
  self.kills[q] = kills
  return kills
end

local function openKills(self, q)
  local kills, open, names = killObjectives(self, q), {}, {}
  local log = kills[1] and api.QuestObjectives(q)
  for _, k in ipairs(kills) do
    local row = log[k.index]
    if not (row and row.finished) then
      local need = (row and row.required) or k.need
      open[#open + 1] = { index = k.index, need = need, places = k.places }
      names[#names + 1] = k.index .. (need == 1 and "!" or "")
    end
  end
  return open, table.concat(names, ",")
end

local function killsOf(q, info, open)
  local out = {}
  for i, k in ipairs(open) do
    local o = info.objectives[k.index]
    out[i] = k.places and { places = Holds.Places(o), need = k.need }
      or {
        npcs = o.npcs,
        need = k.need,
        points = o.points,
        mobs = o.mobs,
        rates = dropRates(q, o),
        arrows = arrowsFor(q, k.index, o),
      }
  end
  return out
end

local function spawnsOf(_, npcId)
  if Holds.spawns[npcId] == nil then Holds.spawns[npcId] = (ns.Mobs and ns.Mobs:Spawns(npcId)) or false end
  return Holds.spawns[npcId] or nil
end

local function soloMax()
  local T = ns.Threat
  return T
    and T.SOLO_MAX
      * T.TankShare(api.PlayerClass(), function(spellId) return api.KnownSpell and api.KnownSpell(spellId) end)
end

function Holds:Max()
  local P, solo = ns.RoutePort, soloMax()
  return solo and solo * ((P and P.Goal(ns.Plan:Goal()).holdShare) or 1)
end

local function keyOf(self, q, level)
  readArrows()
  local open, names = openKills(self, q)
  local faction, max = api.PlayerFaction(), self:Max()
  local quest = q .. ":" .. tostring(faction) .. ":" .. names .. ":" .. tostring(max)
  return quest .. ":" .. level, quest, open, faction, max
end

local function broke(self, q, err)
  self.broken[q] = true
  ns.Journal:Append("threat-error", q, { level = api.PlayerLevel(), text = tostring(err) })
end

local function safeKey(self, q, level)
  local ok, key, quest, open, faction, max = pcall(keyOf, self, q, level)
  if ok then return key, quest, open, faction, max end
  broke(self, q, key)
end

function Holds:Known(q)
  if not ns.Features:IsOn("threatHold") or overrides()[q] or self.broken[q] then return true end
  readArrows()
  if not self.kills[q] and not self.unread[q] then return false end
  local key = safeKey(self, q, api.PlayerLevel() or 1)
  return key == nil or self.assessed[key] ~= nil
end

local frameStart

local function pause()
  if api.Milliseconds() - frameStart >= Holds.FRAME_MS then coroutine.yield() end
end

local function work(self)
  frameStart, self.seen, self.pause = api.Milliseconds(), self.seen or {}, pause
  while true do
    self.job = self.job
      or coroutine.create(function()
        while self.queue[1] do
          self.checking = table.remove(self.queue, 1)
          self:Assess(self.checking)
        end
      end)
    local ok, err = coroutine.resume(self.job)
    if ok and coroutine.status(self.job) ~= "dead" then
      self.pause = nil
      return false
    end
    self.job = nil
    if ok then break end
    broke(self, self.checking, err)
    self.seen = {}
  end
  self.pause, self.seen, self.checking = nil, nil, nil
  return true
end

function Holds:Warm(quests)
  self.queue = quests
  for _, q in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(q) and not self:Known(q) then quests[#quests + 1] = q end
  end
  if self.warming then return false end
  if work(self) then return true end
  local function tick()
    self.warming = false
    if work(self) then
      local route = ns.Facade.Route
      if route and route.Schedule then route:Schedule() end
      return
    end
    self.warming = true
    api.After(0, api.Protect("threat checks", tick))
  end
  self.warming = true
  api.After(0, api.Protect("threat checks", tick))
  return false
end

local function check(self, q, level, quest, open, faction, max)
  self.easy[quest] = self.easy[quest] or {}
  local info = #open > 0 and ns.Threat and ns.Mobs and questInfo(q)
  local a = info
      and ns.Threat.Quest(killsOf(q, info, open), {
        level = level,
        faction = faction,
        source = ns.Mobs,
        size = function(uiMapId) return api.MapSize(uiMapId) end,
        spawns = spawnsOf,
        max = max,
        easy = self.easy[quest],
        seen = self.pause and self.seen,
        pause = self.pause,
      })
    or nil
  if a then
    a.questId, a.questName = q, info.name or ("quest " .. q)
  end
  return a or false
end

function Holds:Assess(q, level)
  if self.broken[q] then return nil end
  level = level or api.PlayerLevel() or 1
  local key, quest, open, faction, max = safeKey(self, q, level)
  if key == nil then return nil end
  if self.assessed[key] == nil then
    if self.pause then
      self.assessed[key] = check(self, q, level, quest, open, faction, max)
    else
      local ok, a = pcall(check, self, q, level, quest, open, faction, max)
      if not ok then
        broke(self, q, a)
        return nil
      end
      self.assessed[key] = a
    end
  end
  return self.assessed[key] or nil
end

function Holds:Nearby(point, level, faction, targets)
  local T, source = ns.Threat, ns.Mobs
  local w, h = api.MapSize(point.uiMapId)
  if not (T and source and w and h) then return nil end
  local max, asked = soloMax(), {}
  for i, t in ipairs(targets or {}) do
    asked[i] = t.npcId .. (t.alone and "!" or "")
  end
  local key = table.concat(
    { "near", point.uiMapId, point.x, point.y, level, tostring(faction), max, table.concat(asked, ",") },
    ":"
  )
  if self.assessed[key] == nil then
    local pull = T.Standing({
      spot = point,
      width = w,
      height = h,
      level = level,
      faction = faction,
      source = source,
      targets = targets,
    })
    self.assessed[key] = pull and T.PullScore(pull, level) > max and pull or false
  end
  local pull = self.assessed[key]
  if not pull then return nil end
  return T.Nearby(pull), pull.target.name
end

function Holds:Held(q)
  if not ns.Features:IsOn("threatHold") or overrides()[q] then return nil end
  local a = self:Assess(q)
  if not (a and a.held) then return nil end
  local signature = tostring(a.back) .. ":" .. tostring(api.PlayerLevel())
  if self.journaled[q] ~= signature then
    self.journaled[q] = signature
    ns.Journal:Append("threat-hold", q, {
      back = a.back,
      score = math.floor(a.score * 100 + 0.5) / 100,
      pull = #a.pull.adds + 1,
      level = api.PlayerLevel(),
      text = a.text,
    })
  end
  return a.back or true
end

function Holds:Later()
  local best
  for _, q in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(q) and (not self.warming or self:Known(q)) and self:Held(q) then
      local a = self:Assess(q)
      if not best or (a.back or math.huge) < (best.back or math.huge) then best = a end
    end
  end
  if not best then return nil end
  return {
    questId = best.questId,
    key = false,
    held = true,
    title = "Quest, held",
    point = best.spot,
    questName = best.questName,
    text = "Later: " .. best.questName .. (best.back and (" at level " .. best.back) or " with help") .. string.format(
      " (a %d-mob pull now)",
      #best.pull.adds + 1
    ),
  }
end

function Holds:Override(q)
  overrides()[q] = api.Now()
  ns.Journal:Append("threat-override", q, { level = api.PlayerLevel() })
  local route = ns.Facade.Route
  if route and route.Unskipped then
    local keys = { [q .. ":o"] = true, [q .. ":t"] = true }
    for i = 1, 8 do
      keys[q .. ":o" .. i] = true
    end
    route:Unskipped(keys)
  end
  if route and route.Refresh then route:Refresh() end
end

function Holds:Limit() return ns.Features:IsOn("threatHold") and self:Max() or nil end

function Holds:Forget()
  self.assessed, self.easy, self.kills, self.unread, self.seen, self.broken = {}, {}, {}, {}, nil, {}
end

ns.Events:On("PLAYER_LEVEL_UP", function()
  Holds.assessed, Holds.broken = {}, {}
end)
ns.Features:OnChange("threatHold", function()
  local route = ns.Facade.Route
  if route and route.Refresh then route:Refresh() end
end)

ns.ThreatHolds = Holds
ns.Boot:Step("Features\\Survival\\Holds.lua")
