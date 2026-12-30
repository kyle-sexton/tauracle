local ns, H = __addon_ns, __harness
local api, Port, Fill, Rules = ns.ClientApi, ns.RoutePort, ns.RouteFill, ns.QuestRules
local route = ns.Facade.Route
local log, player = H.log, H.player

api.WatchWorldMap = function() end
api.QuestObjectiveProgress = function(q, i)
  local o = log.inLog[q] and log.objectives[q] and log.objectives[q][i]
  if not o then return nil end
  return "", o.have or 0, o.need or 1
end

local zoneMin = {}
for _, row in pairs(TauracleData.zones) do
  if row[2] == 0 and row[1] and row[1] > 0 and row[3] and row[3] > 0 then zoneMin[row[1]] = row[3] end
end

local function cached(method)
  local seen = {}
  return function(id)
    if seen[id] == nil then
      local a = ns.Sources:Ask("QuestSource", method, id)
      seen[id] = (a and a.value) or false
    end
    return seen[id] or nil
  end
end
local info, npc = cached("Quest"), cached("Npc")

local function world(p) return p and H.world(p) end
local function yards(a, b)
  if not (a and b) or a.inst ~= b.inst then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function nearestOf(w, ids, points)
  local best
  local function try(p)
    local d = yards(w, world(p))
    if d and (not best or d < best) then best = d end
  end
  for _, id in ipairs(ids or {}) do
    local n = npc(id)
    for _, p in ipairs(n and n.points or {}) do
      try(p)
    end
  end
  for _, p in ipairs(points or {}) do
    try(p)
  end
  return best
end

local look = {
  mob = function(id) return ns.Mobs and ns.Mobs:Mob(id) end,
  dropRate = function(itemId, npcId)
    local a = ns.Sources:Ask("QuestSource", "DropRate", itemId, npcId)
    return a and a.value
  end,
}

local function objectivesOf(q)
  local i = info(q)
  return i and i.objectives or {}
end

local function stand(p)
  local w = world(p)
  if w then
    player.x, player.y, player.inst, player.map = w.x, w.y, w.inst, p.uiMapId
  end
  return w
end

local function markPrerequisites(q)
  local answer = ns.Sources:Ask("QuestSource", "Prerequisites", q)
  local p = answer and answer.value
  local before = p and { table.unpack(p.group) } or {}
  if p and #p.single == 1 then before[#before + 1] = p.single[1] end
  for _, id in ipairs(before) do
    if not log.done[id] then
      log.done[id] = true
      markPrerequisites(id)
    end
  end
end

local function inferBeforeMark(chain, markAt, s, logged)
  local inferred = {}
  if not (s.doneBeforeMark and markAt) then return inferred end
  local function inGap(step)
    local from, to = string.match(step.guide or "", "^(%d+)%-(%d+)")
    from, to = tonumber(from), tonumber(to)
    return from ~= nil and from <= s.inferTo and to >= s.inferFrom
  end
  for i = 1, markAt - 1 do
    for _, e in ipairs(inGap(chain[i]) and chain[i].elements or {}) do
      if e.kind == "turnin" and e.questId and not logged[e.questId] and not log.done[e.questId] then
        log.done[e.questId] = true
        inferred[#inferred + 1] = e.questId
      end
    end
  end
  table.sort(inferred)
  return inferred
end

local function markLogQuests(s)
  for _, list in ipairs({ s.done, s.abandoned or {} }) do
    for _, q in ipairs(list) do
      markPrerequisites(q)
    end
  end
  for _, q in ipairs(s.log) do
    markPrerequisites(q.id)
  end
  for _, q in ipairs(s.log) do
    log.inLog[q.id], log.done[q.id] = true, nil
    if q.complete then log.complete[q.id] = true end
    log.objectives[q.id] = q.objectives
  end
end

local function initWalkLog(s)
  local NEED = s.need
  log.done, log.inLog, log.complete, log.objectives = {}, {}, {}, {}
  log.level, log.xp, log.max = s.level, s.xp, NEED[s.level]
  for _, q in ipairs(s.done) do
    log.done[q] = true
  end
  local logged = {}
  for _, q in ipairs(s.log) do
    logged[q.id] = true
  end
  for _, q in ipairs(s.abandoned or {}) do
    logged[q] = true
  end
  local c =
    { class = s.class, race = s.race, faction = s.faction, level = s.level, game = "FOREVER", variant = "standard" }
  local chain = Port.Chain(ns.GeneratedRoute.guides, c)
  local markAt = s.mark and s.mark.id and Port.Find(chain, s.mark.id) or nil
  local chainAt = {}
  for i, step in ipairs(chain) do
    chainAt[step.id] = i
  end
  local inferred = inferBeforeMark(chain, markAt, s, logged)
  markLogQuests(s)
  return markAt, chainAt, inferred
end

local function initWalkCharacter(s)
  local known = {}
  for _, id in ipairs(s.spells or {}) do
    known[id] = true
  end
  api.KnownSpell = function(id) return known[id] == true end
  local skipped = H.skipped
  for k in pairs(skipped) do
    skipped[k] = nil
  end
  for k, v in pairs(s.skipped or {}) do
    skipped[k] = v
  end
  local abandoned, red = {}, {}
  for _, q in ipairs(s.abandoned or {}) do
    abandoned[q] = 1
  end
  for _, q in ipairs(s.red or {}) do
    red[q] = true
  end
  TauracleCharacter = {
    mode = s.mode or "fast",
    safe = false,
    schema = 1,
    flights = s.flights,
    route = { mark = { standard = s.mark }, abandoned = abandoned, red = red },
  }
  ns.ThreatHolds:Forget()
  ns.ThreatHolds.journaled = {}
  stand(s.at)
  return skipped, abandoned
end

local function selectStepElement(step, cur, ctx, st)
  for _, x in ipairs(step.elements or {}) do
    local status = Port.Element(x, ctx, st)
    if status == "open" then return x, nil end
    if status == "unfinished" and not x.skipIfIncomplete then return { kind = "complete", questId = x.questId }, nil end
  end
  if cur.inserted and string.find(step.id, "^tauracle:work:") then
    for _, x in ipairs(step.elements or {}) do
      if x.kind == "complete" and select(2, Port.Element(x, ctx, st)) == "grey" then return x, true end
    end
  end
  return nil, nil
end

local function nearestPath(tw, npcIds)
  local onPath
  for _, id in ipairs(npcIds) do
    local n = npc(id)
    for _, path in ipairs(n and n.paths or {}) do
      for _, p in ipairs(path.points or {}) do
        local d = yards(tw, world({ uiMapId = path.uiMapId, x = p[1], y = p[2] }))
        if d and (not onPath or d < onPath) then onPath = d end
      end
    end
  end
  return onPath
end

local function attachNpcMetrics(row, qi, e, tw)
  if not qi then return end
  if tw and (e.kind == "accept" or e.kind == "turnin") then
    local ids = e.kind == "accept" and qi.starters or qi.finishers
    local spots = e.kind == "accept" and qi.starts or qi.ends
    row.toNpc = nearestOf(tw, ids, spots)
    row.npcs = #(ids or {}) + #(spots or {})
    row.npcIds = ids or {}
    row.toPath = nearestPath(tw, row.npcIds)
  elseif e.kind == "turnin" then
    row.npcs = #(qi.finishers or {}) + #(qi.ends or {})
  end
end

local function baseWalkRow(step, cur, view, e, q, qi, markAt, chainAt)
  return {
    beforeMark = markAt ~= nil and chainAt[step.id] ~= nil and chainAt[step.id] < markAt or nil,
    id = step.id,
    guide = step.guide,
    variant = step.variant,
    inserted = cur.inserted == true,
    guided = cur.guided and cur.guided.id or nil,
    level = log.level,
    xp = log.xp,
    text = view.text,
    where = view.where,
    kind = e and e.kind or nil,
    questId = q,
    questName = qi and qi.name or nil,
    questLevel = qi and tonumber(qi.level) or nil,
    requiredLevel = qi and qi.requiredLevel or nil,
    location = e and e.location or nil,
    from = { x = player.x, y = player.y, inst = player.inst, map = player.map },
  }
end

local function aimSnapshot(aim)
  if not (aim and aim.point) then return nil end
  return { uiMapId = aim.point.uiMapId, x = aim.point.x, y = aim.point.y, name = aim.name, mode = aim.mode }
end

local function attachTargetMetrics(row, aim, pin, plan, view)
  row.zone = pin and api.MapName(pin.uiMapId) or nil
  row.pin = pin and { uiMapId = pin.uiMapId, x = pin.x, y = pin.y } or nil
  row.aim = aimSnapshot(aim)
  row.plan = plan and { kind = plan.kind, to = plan.to } or nil
  local target = (aim and aim.point) or pin
  local tw = world(target)
  row.zoneMin = target and zoneMin[target.uiMapId] or nil
  row.placed = target ~= nil and tw ~= nil
  row.yards = tw and yards(player, tw) or nil
  row.crossing = tw ~= nil and player.inst ~= -1 and tw.inst ~= player.inst or nil
  row.careful = view.careful and table.concat(view.careful, "\n") or nil
  return target, tw
end

local function attachQuestFlags(row, qi, e, q, st, abandoned)
  if qi and e.kind == "complete" and e.objective then
    local o = qi.objectives[e.objective]
    row.need = o and Fill.Amount(o) or nil
  end
  if not q then return end
  row.gray = Rules.IsGray(q, row.questLevel, log.level) or nil
  row.held = st.Held and st:Held(q) or nil
  row.waits = st.Waits and st:Waits(q) and true or nil
  row.abandoned = abandoned[q] ~= nil or nil
end

local function acceptQuest(q)
  log.inLog[q] = true
  local list, held, all = {}, (info(q) or {}).startItem, true
  for i, o in ipairs(objectivesOf(q)) do
    local need = Fill.Amount(o)
    local has = held ~= nil and o.kind == "item" and o.id == held.id and need <= 1
    list[i] = { have = has and need or 0, need = need, done = has }
    all = all and has
  end
  log.objectives[q] = list
  if all then log.complete[q] = true end
end

local function completeQuest(q, e, work, finish)
  if e.objective then
    work(q, e.objective)
  else
    finish(q)
  end
  for _, o in ipairs(log.objectives[q] or {}) do
    if not o.done then return end
  end
  log.complete[q] = true
end

local function turninQuest(q, row, finish, gain)
  if not log.complete[q] then finish(q) end
  local a = ns.Sources:Ask("QuestSource", "Xp", q)
  local x = a and a.value
  row.reward = x and Rules.Xp(x.xp, x.level, log.level, 60) or 0
  gain(row.reward)
  log.done[q], log.inLog[q], log.complete[q], log.objectives[q] = true, nil, nil, nil
end

local function grindStep(e, ctx, st, toLevel, gain)
  local guard = 0
  while not (Port.Element(e, ctx, st) == "done") and log.level < toLevel and guard < 200 do
    guard = guard + 1
    gain(Fill.MobXp(log.level, log.level, "normal") * 10)
  end
end

local function makeProgress(s)
  local NEED = s.need
  local function gain(n)
    n = math.floor(n)
    while n > 0 and log.level < s.to do
      local take = math.min(n, NEED[log.level] - log.xp)
      log.xp, n = log.xp + take, n - take
      if log.xp >= NEED[log.level] then
        log.level, log.xp = log.level + 1, 0
      end
      log.max = NEED[log.level]
    end
  end
  local function work(q, i)
    local o = objectivesOf(q)[i]
    local list = log.objectives[q]
    if list and list[i] and list[i].done then return end
    if o then
      local _, xp = Fill.Work(o, Fill.Amount(o), { look = look, ctx = { level = log.level } })
      gain(xp or 0)
    end
    log.objectives[q] = list or {}
    local need = o and Fill.Amount(o) or 1
    log.objectives[q][i] = { have = need, need = need, done = true }
  end
  local function finish(q)
    for i = 1, math.max(#objectivesOf(q), #(log.objectives[q] or {})) do
      work(q, i)
    end
    log.complete[q] = true
  end
  return gain, work, finish
end

local function applyWalkAction(step, ctx, st, e, q, row, repeats, s, skipped, gain, work, finish)
  if not e or repeats > 2 then
    row.stuck = true
    skipped[Port.Key(step)] = true
  elseif e.kind == "accept" then
    acceptQuest(q)
  elseif e.kind == "complete" then
    completeQuest(q, e, work, finish)
  elseif e.kind == "turnin" then
    turninQuest(q, row, finish, gain)
  elseif e.kind == "xp" then
    grindStep(e, ctx, st, s.to, gain)
  elseif e.kind == "fp" then
    local zone = ns.Sources:Ask("TravelSource", "FlightMasterIn", s.faction, player.map)
    ns.Flights:Learned(ns.Flights:At(player) or (zone and zone.value), { e.location })
  end
end

function __walk(s)
  local markAt, chainAt, inferred = initWalkLog(s)
  local skipped, abandoned = initWalkCharacter(s)
  local gain, work, finish = makeProgress(s)
  local out, lastKey, repeats = {}, nil, 0
  local NOW = 2000
  api.Now = function() return NOW end
  while log.level < s.to and #out < s.limit do
    NOW = NOW + 600
    route.lastId, route.current = false, nil
    local ok, cur = pcall(route.Refresh, route)
    if not ok then
      out[#out + 1] = { error = tostring(cur), level = log.level }
      break
    end
    if not cur then
      out[#out + 1] = { ended = true, level = log.level }
      break
    end
    local step = cur.value
    local _, ctx, st = route:Window()
    ctx = ctx or route:Context()
    local e, grayWork = selectStepElement(step, cur, ctx, st)
    local view = route:View(step, ctx, st)
    local q = e and e.questId
    local qi = q and info(q)
    local row = baseWalkRow(step, cur, view, e, q, qi, markAt, chainAt)
    row.grayWork = grayWork
    local target, tw = attachTargetMetrics(row, route:Aim(step, ctx), route:Point(step), route.plan, view)
    attachNpcMetrics(row, qi, e, tw)
    attachQuestFlags(row, qi, e, q, st, abandoned)
    out[#out + 1] = row
    if tw then stand(target) end
    local key = tostring(step.id)
      .. ":"
      .. tostring(e and e.kind)
      .. ":"
      .. tostring(q)
      .. ":"
      .. tostring(e and e.objective)
    repeats = key == lastKey and repeats + 1 or 0
    lastKey = key
    applyWalkAction(step, ctx, st, e, q, row, repeats, s, skipped, gain, work, finish)
  end
  return { steps = out, inferred = inferred }
end
