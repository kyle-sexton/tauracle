local _, ns = ...

local api = ns.ClientApi

local Holds = { assessed = {}, spawns = {}, journaled = {} }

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

local function openKills(q)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
  local info = answer and answer.value
  local log = api.QuestObjectives(q)
  local out, open = {}, {}
  if info and info.special and math.floor(info.special / NEEDS_EVENT) % 2 == 1 then return out, info, "" end
  for i, o in ipairs(info and info.objectives or {}) do
    if KILL[o.kind] and o.npcs and #o.npcs > 0 and not (log[i] and log[i].finished) then
      out[#out + 1] = { npcs = o.npcs, need = (log[i] and log[i].required) or o.required or o.count, points = o.points, mobs = o.mobs, rates = dropRates(q, o) }
      open[#open + 1] = i
    end
  end
  return out, info, table.concat(open, ",")
end

local function spawnsOf(_, npcId)
  if Holds.spawns[npcId] == nil then Holds.spawns[npcId] = (ns.Mobs and ns.Mobs:Spawns(npcId)) or false end
  return Holds.spawns[npcId] or nil
end

local function soloMax()
  local T = ns.Threat
  return T and T.SOLO_MAX * T.TankShare(api.PlayerClass(), function(spellId) return api.KnownSpell and api.KnownSpell(spellId) end)
end

function Holds:Max()
  local P, solo = ns.RoutePort, soloMax()
  return solo and solo * ((P and P.Goal(ns.Plan:Goal()).holdShare) or 1)
end

function Holds:Assess(q, level)
  level = level or api.PlayerLevel() or 1
  local faction = api.PlayerFaction()
  local kills, info, open = openKills(q)
  local max = self:Max()
  local key = q .. ":" .. level .. ":" .. tostring(faction) .. ":" .. open .. ":" .. tostring(max)
  if self.assessed[key] == nil then
    local a = #kills > 0 and ns.Threat and ns.Mobs and ns.Threat.Quest(kills, { level = level, faction = faction, source = ns.Mobs,
      size = function(uiMapId) return api.MapSize(uiMapId) end, spawns = spawnsOf, max = max }) or nil
    if a then a.questId, a.questName = q, info and info.name or ("quest " .. q) end
    if a and a.held and level >= (ns.Threat.CLEARED[q] or math.huge) then a.held, a.back, a.text = false, level, ns.Threat.Warning(a.pull, level, level) end
    self.assessed[key] = a or false
  end
  return self.assessed[key] or nil
end

function Holds:Nearby(point, level, faction, targets)
  local T, source = ns.Threat, ns.Mobs
  local w, h = api.MapSize(point.uiMapId)
  if not (T and source and w and h) then return nil end
  local max, asked = soloMax(), {}
  for i, t in ipairs(targets or {}) do asked[i] = t.npcId .. (t.alone and "!" or "") end
  local key = table.concat({ "near", point.uiMapId, point.x, point.y, level, tostring(faction), max, table.concat(asked, ",") }, ":")
  if self.assessed[key] == nil then
    local pull = T.Standing({ spot = point, width = w, height = h, level = level, faction = faction, source = source, targets = targets })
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
    ns.Journal:Append("threat-hold", q, { back = a.back, score = math.floor(a.score * 100 + 0.5) / 100, pull = #a.pull.adds + 1,
      level = api.PlayerLevel(), text = a.text })
  end
  return a.back or true
end

function Holds:Later()
  local best
  for _, q in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(q) and self:Held(q) then
      local a = self:Assess(q)
      if not best or (a.back or math.huge) < (best.back or math.huge) then best = a end
    end
  end
  if not best then return nil end
  return { questId = best.questId, key = false, held = true, title = "Quest, held", point = best.spot, questName = best.questName,
    text = "Later: " .. best.questName .. (best.back and (" at level " .. best.back) or " with help")
      .. string.format(" (a %d-mob pull now)", #best.pull.adds + 1) }
end

function Holds:Override(q)
  overrides()[q] = api.Now()
  ns.Journal:Append("threat-override", q, { level = api.PlayerLevel() })
  local route = ns.Facade.Route
  if route and route.Unskipped then
    local keys = { [q .. ":o"] = true, [q .. ":t"] = true }
    for i = 1, 8 do keys[q .. ":o" .. i] = true end
    route:Unskipped(keys)
  end
  if route and route.Refresh then route:Refresh() end
end

function Holds:Forget() self.assessed = {} end

for _, event in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" }) do
  ns.Events:On(event, function() Holds:Forget() end)
end
ns.Features:OnChange("threatHold", function()
  local route = ns.Facade.Route
  if route and route.Refresh then route:Refresh() end
end)

ns.ThreatHolds = Holds
ns.Boot:Step("Features\\Survival\\Holds.lua")
