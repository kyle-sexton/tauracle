local ns = __addon_ns
local api = ns.ClientApi
local Port, Filter, Rules = ns.RoutePort, ns.RouteFilter, ns.QuestRules
local route = ns.Facade.Route
local LIMITS = __limits
local FRAMES = __frames
local holds = __threat and ns.ThreatHolds or nil
ns.ThreatHolds = nil
if holds then holds.Guides = function() return __arrows.route, __arrows.aggregate end end

local function fake(kind)
  local object = { kind = kind, shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake("Frame") end
api.Global = function(name) return name == "TauracleData" and TauracleData or fake("UIParent") end
api.InCombat = function() return false end
api.PlayerFaction = function() return __faction end
local currentClass
api.PlayerClass = function() return currentClass end
api.PlayerClassId = function() return nil end
api.PlayerRaceId = function() return nil end
api.QuestGreenRange = function() return 5 end
api.QuestDifficulty = function() return nil end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
ns.Journal.Append = function() end
ns.Journal.AppendChanged = function() end

local function frameUp(uiMapId, mapType)
  local m = uiMapId and FRAMES[uiMapId]
  for _ = 1, 8 do
    if not m then return nil end
    if m.type == mapType then return m.id end
    if m.type < mapType then return nil end
    m = FRAMES[m.parent]
  end
  return nil
end
api.MapToWorld = function(uiMapId, x, y)
  local f = uiMapId and x and y and FRAMES[uiMapId]
  if not f then return nil end
  local fx, fy = (x - f.u0) / (f.u1 - f.u0), (y - f.v0) / (f.v1 - f.v0)
  return f.maxY - fx * (f.maxY - f.minY), f.maxX - fy * (f.maxX - f.minX), f.inst
end
local function toMap(instance, x, y, uiMapId)
  local f = uiMapId and FRAMES[uiMapId]
  if not (f and x and y) or (instance and instance ~= f.inst) then return nil end
  local fx, fy = (f.maxY - x) / (f.maxY - f.minY), (f.maxX - y) / (f.maxX - f.minX)
  return f.u0 + fx * (f.u1 - f.u0), f.v0 + fy * (f.v1 - f.v0)
end
api.MapPosFromWorld = function(instance, x, y, uiMapId) return toMap(instance, x, y, uiMapId) end
api.WorldToMap = function(instance, x, y, uiMapId)
  local mx, my = toMap(instance, x, y, uiMapId)
  if not mx or mx < 0 or mx > 1 or my < 0 or my > 1 then return nil end
  return mx, my
end
api.MapSize = function(uiMapId)
  local f = uiMapId and FRAMES[uiMapId]
  if not f then return nil end
  return (f.maxY - f.minY) / (f.u1 - f.u0), (f.maxX - f.minX) / (f.v1 - f.v0)
end
api.MapZone = function(uiMapId) return frameUp(uiMapId, 3) end
api.MapContinent = function(uiMapId) return frameUp(uiMapId, 2) end
api.MapType = function(uiMapId) return uiMapId and FRAMES[uiMapId] and FRAMES[uiMapId].type or nil end
api.MapName = function(uiMapId) return uiMapId and FRAMES[uiMapId] and FRAMES[uiMapId].name or nil end
api.SubZoneText = function() return "" end
api.AreaName = function() return nil end

local player = { x = 0, y = 0, inst = -1, map = nil }
local function standAt(point)
  local wx, wy, inst = api.MapToWorld(point.uiMapId, point.x, point.y)
  if not wx then return false end
  player.x, player.y, player.inst, player.map = wx, wy, inst, point.uiMapId
  return true
end
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return player.map end
api.PlayerMapPosition = function()
  if not player.map then return nil end
  return player.map, toMap(player.inst, player.x, player.y, player.map)
end

local qs = ns.SourceAdapters.TauracleData.provides.QuestSource
local log = { done = {}, inLog = {}, complete = {}, objDone = {}, level = 1 }
local infoCache, npcCache = {}, {}
local function info(q)
  if infoCache[q] == nil then infoCache[q] = qs:Quest(q) or false end
  return infoCache[q] or nil
end
local function npcInfo(id)
  if npcCache[id] == nil then npcCache[id] = qs:Npc(id) or false end
  return npcCache[id] or nil
end
api.IsQuestCompleted = function(q) return log.done[q] == true end
api.IsQuestInLog = function(q) return log.inLog[q] == true end
api.IsQuestComplete = function(q) return log.complete[q] == true end
local function objectiveDone(q, i) return log.complete[q] == true or (log.objDone[q] and log.objDone[q][i]) == true end
api.QuestObjectiveDone = objectiveDone
api.QuestObjectiveCount = function(q)
  local i = info(q)
  return math.max(1, #(i and i.objectives or {}))
end
api.QuestObjectives = function(q)
  local out = {}
  if not log.inLog[q] then return out end
  local objectives = (info(q) or {}).objectives or {}
  for i = 1, api.QuestObjectiveCount(q) do
    local fin = objectiveDone(q, i)
    local required = (objectives[i] and (objectives[i].required or objectives[i].count)) or 0
    out[i] = { fulfilled = fin and required or 0, required = required, finished = fin }
  end
  return out
end
api.QuestLogIds = function() return {} end
api.PlayerLevel = function() return log.level end
api.PlayerXP = function() return 0, 1000 end
local hostile = false
api.HostileTarget = function() return hostile end
api.UnitInSight = function() return nil end
api.OnTaxi = function() return false end
api.MacroSlot = function() return nil end
api.ItemCount = function() return 0 end
api.QuestObjectiveProgress = function() return nil end
api.Money = function() return nil end
api.SkillRank = function() return nil end
api.KnownSpell = function() return false end

local realPre = qs.Prerequisites
qs.Prerequisites = function(self, id)
  local p = realPre(self, id)
  if p then
    p.single, p.group, p.exclusive = {}, {}, {}
  end
  return p
end
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.TauracleData)
registry:Register(ns.SourceAdapters.NextStep)
registry:Register(ns.SourceAdapters.RestedXPTravel)
registry:Load()
ns.Sources = registry
if __fixture then __fixture(ns) end
ns.RouteChoices = {
  Skipped = function() return {} end,
  Excluded = function() return nil end,
  Note = function() return nil end,
  Forget = function() end,
}

local function worldOf(point)
  if not point then return nil end
  local x, y, inst = api.MapToWorld(point.uiMapId, point.x, point.y)
  return x and { x = x, y = y, inst = inst } or nil
end
local function yards(a, b)
  if not (a and b) or a.inst ~= b.inst then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end
local function round(v) return v and math.floor(v + 0.5) or nil end
local function band(a, b)
  local shared, place = 0, 1
  while a > 0 and b > 0 do
    if a % 2 == 1 and b % 2 == 1 then shared = shared + place end
    a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
  end
  return shared
end
if __envOnly then
  __env = {
    log = log,
    info = info,
    npcInfo = npcInfo,
    worldOf = worldOf,
    yards = yards,
    standAt = standAt,
    holds = holds,
    prerequisites = realPre,
    band = band,
    setClass = function(class) currentClass = class end,
  }
  return
end

local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local contexts = {}
for _, variant in ipairs({ "standard", "survival" }) do
  for _, race in ipairs(__races) do
    for _, class in ipairs(CLASSES) do
      contexts[#contexts + 1] = {
        class = class,
        race = race,
        faction = __faction,
        game = "FOREVER",
        gender = "MALE",
        locale = "enUS",
        variant = variant,
        safe = variant == "survival",
        mode = "fast",
        skipped = {},
      }
    end
  end
end

local out, stats = {}, { steps = 0, elements = 0, aimed = 0, errors = 0, byKind = {} }
local function flag(kind, row, extra)
  local r = {}
  for k, v in pairs(row) do
    r[k] = v
  end
  for k, v in pairs(extra or {}) do
    r[k] = v
  end
  r.kind = kind
  out[#out + 1] = r
end

local function aimFrom(step, ctx, where, hostileNow)
  if not standAt(where) then return nil end
  hostile = hostileNow or false
  local ok, aim = pcall(route.Aim, route, step, ctx)
  hostile = false
  if not ok then
    stats.errors = stats.errors + 1
    return { error = tostring(aim) }
  end
  if not (aim and aim.point) then return nil end
  return {
    mode = aim.mode,
    uiMapId = aim.point.uiMapId,
    x = aim.point.x,
    y = aim.point.y,
    world = worldOf(aim.point),
    name = aim.name,
    patrol = aim.patrol,
    path = aim.path,
  }
end

local function planFrom(step, ctx, where)
  if not standAt(where) then return nil end
  route.Context = function() return ctx end
  local ok, plan = pcall(route.Guide, route, step)
  if not ok then
    stats.errors = stats.errors + 1
    return { error = tostring(plan) }
  end
  return plan and { kind = plan.kind, text = plan.text } or nil
end

local function nearestGuide(w, gpts)
  local best, at
  for _, g in ipairs(gpts) do
    local d = yards(w, g.world)
    if d and (not best or d < best) then
      best, at = d, g
    end
  end
  return best, at
end

local function objectivePlaces(o)
  local src = o.kind == "item" and Rules.ItemSource(o, npcInfo)
  local rows = src and ((src.kind == "object" and src.objects) or (src.kind == "npc" and src.npcs))
  local list = {}
  if rows then
    for _, r in ipairs(rows) do
      for _, p in ipairs(r.points or {}) do
        list[#list + 1] = p
      end
    end
  else
    for _, p in ipairs(o.points or {}) do
      list[#list + 1] = p
    end
  end
  return list
end

local NPC_MODES = { npc = true, path = true, sight = true, trail = true }

local function toSegment(p, a, b)
  local dx, dy = b.x - a.x, b.y - a.y
  local l = dx * dx + dy * dy
  local t = l > 0 and ((p.x - a.x) * dx + (p.y - a.y) * dy) / l or 0
  t = math.max(0, math.min(1, t))
  return math.sqrt((p.x - a.x - t * dx) ^ 2 + (p.y - a.y - t * dy) ^ 2)
end

local function walksNear(path, gpts)
  local best
  for _, line in ipairs(path or {}) do
    for _, xy in ipairs(line.points or {}) do
      local w = worldOf({ uiMapId = line.uiMapId, x = xy[1], y = xy[2] })
      for i, g in ipairs(gpts) do
        local h = gpts[i + 1] or g
        if w and g.world and h.world and w.inst == g.world.inst and h.world.inst == w.inst then
          local d = toSegment(w, g.world, h.world)
          if not best or d < best then best = d end
        end
      end
    end
  end
  return best
end

local function collectGuidePoints(step)
  local own = Port.MapPoint(step.point, api.MapPosFromWorld)
  local gpts, all = {}, { step.point }
  for _, p in ipairs(step.points or {}) do
    all[#all + 1] = p
  end
  for _, p in ipairs(all) do
    local mp = Port.MapPoint(p, api.MapPosFromWorld)
    if mp then gpts[#gpts + 1] = { uiMapId = mp.uiMapId, x = mp.x, y = mp.y, world = worldOf(mp) } end
  end
  return own, gpts
end

local function stepTargets(step)
  local targets = {}
  for _, e in ipairs(step.elements) do
    if e.kind == "target" and e.name then targets[#targets + 1] = string.lower(e.name) end
  end
  return targets
end

local function isTargeted(targets, name)
  name = string.lower(name or "")
  for _, t in ipairs(targets) do
    if name == t or string.sub(name, 1, #t + 1) == t .. " " or string.sub(t, 1, #name + 1) == name .. " " then
      return true
    end
  end
  return false
end

local function anyApplies(filter, ctxs)
  if not filter then return true end
  for _, c in ipairs(ctxs) do
    if Filter.Applies(filter, c) then return true end
  end
  return false
end

local function checkAcceptHeld(e, row, guide, step)
  if not (e.kind == "accept" and holds and not Port.GroupOnly(step)) then return end
  local top = tonumber(string.match(guide.name or "", "^%d+%-(%d+)"))
  local a = top and holds:Assess(e.questId, top)
  if a and a.held then flag("accept-held", row, { level = top, back = a.back, threat = a.text }) end
end

local function checkGiverElement(e, q, row, targets, guide, step)
  local ids = (e.kind == "accept" and q.starters or q.finishers) or {}
  local found, named, spots = 0, 0, 0
  for _, id in ipairs(ids) do
    local n = npcInfo(id)
    if n then
      found = found + 1
      if isTargeted(targets, n.name) then named = named + 1 end
      spots = spots + #(n.points or {}) + #(n.paths or {})
    end
  end
  if #targets > 0 and found > 0 and named == 0 then flag("npc-not-giver", row, { target = targets[1] }) end
  if spots == 0 and #ids > 0 then flag("no-data-spot", row) end
  checkAcceptHeld(e, row, guide, step)
end

local function checkCompleteElement(e, q, row)
  if not (e.item and e.objective) then return end
  for j, o in ipairs(q.objectives or {}) do
    if o.kind == "item" and o.id == e.item and j ~= e.objective then
      flag("objective-index", row, { item = e.item, itemObjective = j })
    end
  end
end

local function auditQuestElement(e, base, guide, step, targets, quests, level)
  stats.elements = stats.elements + 1
  local row = {}
  for k, v in pairs(base) do
    row[k] = v
  end
  row.element, row.questId, row.objective = e.kind, e.questId, e.objective
  local q = info(e.questId)
  if not q then
    flag("quest-missing", row)
    return level
  end
  row.questName = q.name
  local ql = tonumber(q.level)
  level = level or (ql and ql > 0 and ql) or nil
  local races = q.races or 0
  if races ~= 0 and band(races, __knownRaces) == races and band(races, __factionRaces) == 0 then
    flag("quest-other-faction", row, { races = races })
  end
  if e.kind == "accept" or e.kind == "turnin" then
    checkGiverElement(e, q, row, targets, guide, step)
  elseif e.kind == "complete" then
    checkCompleteElement(e, q, row)
  end
  quests[#quests + 1] = { e = e, q = q, row = row }
  if e.kind == "turnin" then
    log.inLog[e.questId], log.complete[e.questId] = true, true
  end
  if e.kind == "complete" then log.inLog[e.questId] = true end
  return level
end

local function collectQuests(step, base, guide, targets, ctxs)
  log.done, log.inLog, log.complete, log.objDone = {}, {}, {}, {}
  local quests, level = {}, nil
  for _, e in ipairs(step.elements) do
    if
      e.questId
      and (e.kind == "accept" or e.kind == "turnin" or e.kind == "complete")
      and anyApplies(e.filter, ctxs)
    then
      level = auditQuestElement(e, base, guide, step, targets, quests, level)
    end
  end
  for _, e in ipairs(step.elements) do
    if e.kind == "accept" and e.questId then
      log.inLog[e.questId], log.complete[e.questId] = nil, nil
    end
  end
  return quests, level
end

local function objectiveItem(q, item)
  for _, o in ipairs(q.objectives or {}) do
    if o.kind == "item" and o.id == item then return true end
  end
  return false
end

local function giverHasSpot(e, q)
  for _, id in ipairs((e.kind == "accept" and q.starters or q.finishers) or {}) do
    local n = npcInfo(id)
    if n and (#(n.points or {}) > 0 or #(n.paths or {}) > 0) then return true end
  end
  return #((e.kind == "accept" and q.starts or q.ends) or {}) > 0
end

local function objectiveHasSpot(e, q)
  for i, o in ipairs(q.objectives or {}) do
    if (not e.objective or e.objective == i) and #objectivePlaces(o) > 0 then return true end
  end
  for _, o in ipairs(q.extraObjectives or {}) do
    if (not e.objective or e.objective == o.index) and #(o.points or {}) > 0 then return true end
  end
  return false
end

local function somewhere(e, q)
  if e.kind ~= "complete" then return giverHasSpot(e, q) end
  return objectiveHasSpot(e, q)
end

local function checkMissingArrow(step, ctx, approach, quests, gpts, first, aimA, aimG)
  local listed, placed = false, false
  for _, x in ipairs(quests) do
    local wants = not (
      (x.e.kind == "accept" and x.q.startItem)
      or (x.e.kind == "complete" and x.e.item and not objectiveItem(x.q, x.e.item))
    )
    listed = listed or wants
    placed = placed or (wants and somewhere(x.e, x.q))
  end
  local groupNoPoint = step.point == nil and Port.GroupOnly(step)
  if listed and not aimA and not aimG and #gpts == 0 and not groupNoPoint then
    local plan = approach and planFrom(step, ctx, approach)
    if not plan then flag("no-arrow", first, { unplaced = not placed or nil }) end
  end
end

local function buildJudgeRow(aim, at, first, extra)
  local r = {
    mode = aim.mode,
    aimName = aim.name,
    dataMap = aim.uiMapId,
    dataX = aim.x,
    dataY = aim.y,
    dataWorld = aim.world,
    nearMap = at and at.uiMapId,
    nearX = at and at.x,
    nearY = at and at.y,
    nearWorld = at and at.world,
  }
  for k, v in pairs(extra or {}) do
    r[k] = v
  end
  local qi = info(r.questId or first.questId)
  local o = qi and qi.objectives and qi.objectives[r.onlyObjective or first.objective or 0]
  if o then
    r.objectiveKind, r.objectiveId = o.kind, o.id
  end
  return r
end

local function judgeAim(aim, limit, kind, extra, gpts, first)
  if not aim or #gpts == 0 then return end
  if not aim.world then
    flag("unmeasured", first, { what = "aim", uiMapId = aim.uiMapId })
    return
  end
  local d, at = nearestGuide(aim.world, gpts)
  if d and extra and extra.patrol and aim.path then d = math.min(d, walksNear(aim.path, gpts) or d) end
  local r = buildJudgeRow(aim, at, first, extra)
  if not d then
    flag(kind .. "-elsewhere", first, r)
  elseif d > limit then
    r.yards = round(d)
    flag(kind, first, r)
  end
end

local function collectNpcIds(quests, lead)
  local npcIds = {}
  for _, x in ipairs(quests) do
    if x.e.kind == "accept" or x.e.kind == "turnin" then
      for _, id in ipairs((x.e.kind == "accept" and x.q.starters or x.q.finishers) or {}) do
        npcIds[#npcIds + 1] = id
      end
    end
  end
  if lead and lead.patrol and #npcIds == 0 then
    for _, x in ipairs(quests) do
      if x.e.kind == "complete" then
        for i, o in ipairs(x.q.objectives or {}) do
          if not x.e.objective or x.e.objective == i then
            for _, id in ipairs(o.npcs or {}) do
              npcIds[#npcIds + 1] = id
            end
          end
        end
      end
    end
  end
  return npcIds
end

local function judgeSingleObjectives(step, ctx, own, quests, gpts, first)
  if not own then return end
  for _, x in ipairs(quests) do
    local n = #(x.q.objectives or {})
    if x.e.kind == "complete" and not x.e.objective and n >= 2 then
      for i = 1, n do
        log.objDone[x.e.questId] = {}
        for j = 1, n do
          if j ~= i then log.objDone[x.e.questId][j] = true end
        end
        local one = aimFrom(step, ctx, own, true)
        log.objDone[x.e.questId] = nil
        if one and one.mode == "spawn" then
          judgeAim(one, LIMITS.objective, "objective-off", { onlyObjective = i, questId = x.e.questId }, gpts, first)
        end
      end
    end
  end
end

local function judgeStepAim(step, ctx, own, quests, gpts, first, aimA, aimG)
  local lead = aimA or aimG
  if not lead then return end
  local npcIds = collectNpcIds(quests, lead)
  if lead.patrol then
    if aimG and aimG.mode ~= "trail" and aimG.mode ~= "sight" then
      judgeAim(aimG, LIMITS.npc, "giver-off", { npcIds = npcIds, patrol = true }, gpts, first)
    end
  elseif NPC_MODES[lead.mode] then
    judgeAim(aimA, LIMITS.npc, "giver-off", { npcIds = npcIds }, gpts, first)
  elseif lead.mode == "spawn" then
    judgeAim(aimG, LIMITS.objective, "objective-off", nil, gpts, first)
    judgeSingleObjectives(step, ctx, own, quests, gpts, first)
  end
end

local function checkCrossingFrom(step, ctx, where, own, target, first)
  local plan = planFrom(step, ctx, where)
  if not (plan and (plan.kind == "crossing" or plan.kind == "dock")) then return end
  local tw = (target and target.world) or (own and worldOf(own))
  local d = yards(worldOf(where), tw)
  if d and d < LIMITS.crossing then
    flag("false-crossing", first, {
      yards = round(d),
      plan = plan.text,
      from = where == own and "guide" or "approach",
      aimName = target and target.name,
      dataMap = target and target.uiMapId,
      dataX = target and target.x,
      dataY = target and target.y,
    })
  end
end

local function checkCrossings(step, ctx, approach, own, aimA, aimG, first)
  if approach then checkCrossingFrom(step, ctx, approach, own, aimA, first) end
  if own then checkCrossingFrom(step, ctx, own, own, aimG, first) end
end

local function sourcedBy(o, name)
  for _, id in ipairs(o.npcs or {}) do
    local n = npcInfo(id)
    if n and n.name == name then return true end
  end
  for _, rows in ipairs({ o.objects or {}, o.mobs or {} }) do
    for _, row in ipairs(rows) do
      if row.name == name then return true end
    end
  end
  return false
end

local function checkSeedObjective(x, i, o, spotsOn, stepTarget)
  local match = x.e.item and (o.kind == "item" and o.id == x.e.item and (not stepTarget or sourcedBy(o, stepTarget)))
    or (not x.e.item and (not x.e.objective or x.e.objective == i))
  if not match then return end
  local spot, origin = spotsOn:Best(x.e.questId, i)
  if not (spot and origin == "seed" and spot.x) then return end
  local places = objectivePlaces(o)
  local best
  for _, p in ipairs(places) do
    local d = yards(spot, worldOf(p))
    if d and (not best or d < best) then best = d end
  end
  if #places > 0 and (not best or best > LIMITS.objective) then
    flag("seed-spot-off", x.row, { onlyObjective = i, objectiveName = o.name, yards = round(best), sub = spot.sub })
  end
end

local function checkSeedSpots(step, quests)
  local spotsOn = ns.QuestSpots
  if not spotsOn then return end
  local stepTarget
  for _, t in ipairs(step.elements) do
    if not stepTarget and t.kind == "target" and t.name then stepTarget = t.name end
  end
  for _, x in ipairs(quests) do
    if x.e.kind == "complete" then
      for i, o in ipairs(x.q.objectives or {}) do
        checkSeedObjective(x, i, o, spotsOn, stepTarget)
      end
    end
  end
end

local function auditStep(source, guide, gi, si, step, ctx, who, approach, ctxs)
  local own, gpts = collectGuidePoints(step)
  local base = {
    source = source,
    guide = guide.name,
    group = guide.group,
    gi = gi,
    step = si,
    id = step.id,
    text = step.text,
    filter = step.filter,
    who = who,
    class = ctx.class,
    race = ctx.race,
    variant = ctx.variant,
    guideMap = own and own.uiMapId,
    guideX = own and own.x,
    guideY = own and own.y,
  }
  local targets = stepTargets(step)
  for _, g in ipairs(gpts) do
    if not g.world then flag("unmeasured", base, { what = "guide point", uiMapId = g.uiMapId }) end
  end
  local quests, level = collectQuests(step, base, guide, targets, ctxs)
  if #quests == 0 then return end
  stats.aimed = stats.aimed + 1
  log.level = math.max(1, level or tonumber(string.match(guide.name or "", "^(%d+)")) or 1)
  ctx.level = log.level
  currentClass = ctx.class
  local first = quests[1].row
  local fromA = approach or own
  local aimA = fromA and aimFrom(step, ctx, fromA, false)
  local aimG = own and aimFrom(step, ctx, own, true)
  if (aimA and aimA.error) or (aimG and aimG.error) then
    flag("aim-error", first, { error = (aimA and aimA.error) or aimG.error })
    return
  end
  checkMissingArrow(step, ctx, approach, quests, gpts, first, aimA, aimG)
  judgeStepAim(step, ctx, own, quests, gpts, first, aimA, aimG)
  checkCrossings(step, ctx, approach, own, aimA, aimG, first)
  checkSeedSpots(step, quests)
end

local function completesWith(step, ctx)
  if step.completewith then return true end
  for _, line in ipairs(step.completewithIf or {}) do
    if Filter.Applies(line.filter, ctx) then return line.value ~= nil end
  end
  return false
end

stats.covered = {}
for _, r in ipairs(__routes) do
  for gi, guide in ipairs(r.guides) do
    local mine = {}
    for _, c in ipairs(contexts) do
      if
        (guide.variant == nil or c.variant == guide.variant)
        and (guide.faction == nil or guide.faction == c.faction)
        and Filter.Applies(guide.filter, c)
      then
        mine[#mine + 1] = c
      end
    end
    local prev
    for si, step in ipairs(guide.steps) do
      step.id = (guide.name or "?") .. "#" .. (step.n or si)
      local ctx, who, ctxs = nil, 0, {}
      for _, c in ipairs(mine) do
        if Filter.Applies(step.filter, c) and not completesWith(step, c) then
          who = who + 1
          ctx = ctx or c
          ctxs[#ctxs + 1] = c
        end
      end
      local own = Port.MapPoint(step.point, api.MapPosFromWorld)
      if ctx and not step.optional then
        stats.steps = stats.steps + 1
        local key = r.source .. ":" .. (guide.variant or "any")
        stats.covered[key] = (stats.covered[key] or 0) + 1
        auditStep(r.source, guide, gi, step.n or si, step, ctx, who, r.source == "route" and prev or nil, ctxs)
      end
      if own then prev = own end
    end
  end
end

for _, row in ipairs(out) do
  stats.byKind[row.kind] = (stats.byKind[row.kind] or 0) + 1
end
__audit = { findings = out, stats = stats }
