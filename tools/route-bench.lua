local ns = __addon_ns
local api = ns.ClientApi
local E = __env
local Port, Fill, Rules, Flights = ns.RoutePort, ns.RouteFill, ns.QuestRules, ns.Flights
local M = __model
local NEED, BASE = __need, __baseXp
local OPT, KNOWN = __options or {}, __known or {}
local Pace, Threat = ns.RoutePace, ns.Threat
local WALK, FLY_FROM = ns.Facade.Route.WALK_SPEED, ns.Facade.Route.FLY_FROM
Flights.ready = true

local function yards(a, b) return E.yards(a, b) end

local xpCache = {}
local function questXp(q)
  if xpCache[q] == nil then
    local a = ns.Sources:Ask("QuestSource", "Xp", q)
    xpCache[q] = (a and a.value) or false
  end
  return xpCache[q] or nil
end
local function questLevel(q)
  local i = E.info(q)
  local l = i and tonumber(i.level)
  if l and l > 0 then return l end
  local x = questXp(q)
  return x and x.level or nil
end
local function baseXp(q)
  if BASE[q] then return BASE[q] end
  local x = questXp(q)
  return x and x.xp or 0
end

local function npcPlaces(ids)
  local out = {}
  for _, id in ipairs(ids or {}) do
    local n = E.npcInfo(id)
    for _, p in ipairs(n and n.points or {}) do
      out[#out + 1] = p
    end
  end
  return out
end
local function objectivePlaces(o)
  local src = o.kind == "item" and Rules.ItemSource(o, E.npcInfo)
  local rows = src and ((src.kind == "object" and src.objects) or (src.kind ~= "object" and src.npcs))
  local list = {}
  for _, r in ipairs(rows or {}) do
    for _, p in ipairs(r.points or {}) do
      list[#list + 1] = p
    end
  end
  if #list == 0 then
    for _, p in ipairs(o.points or {}) do
      list[#list + 1] = p
    end
  end
  if #list == 0 then
    for _, p in ipairs(npcPlaces(o.npcs)) do
      list[#list + 1] = p
    end
  end
  return list
end
local function stepPlaces(step)
  local out = {}
  if step.point then
    local mp = Port.MapPoint(step.point, api.MapPosFromWorld)
    if mp then out[#out + 1] = mp end
  end
  for _, p in ipairs(step.points or {}) do
    local mp = Port.MapPoint(p, api.MapPosFromWorld)
    if mp then out[#out + 1] = mp end
  end
  return out
end

local masters
local function flightMasters()
  if not masters then
    masters = {}
    for _, m in ipairs(Flights:Masters()) do
      if #m.names == 1 and not m.to then masters[#masters + 1] = m end
    end
  end
  return masters
end

if OPT.ahead then Port.REALIGN_RED = OPT.ahead end

local own
if OPT.holds or OPT.chains then
  for _, read in ipairs({ "PlayerRaceFile", "PlayerGender", "Locale" }) do
    api[read] = function() return nil end
  end
  if OPT.holds then ns.ThreatHolds = E.holds end
  if OPT.chains then ns.SourceAdapters.TauracleData.provides.QuestSource.Prerequisites = E.prerequisites end
  own = ns.Facade.Route:Context().state
end

local KILL, NEEDS_EVENT = { item = true, creature = true, killcredit = true }, 2

local function findStartMap(chain)
  for _, s in ipairs(chain) do
    if s.point and s.point.uiMapId then return s.point.uiMapId end
  end
  return nil
end

local function seedDoneBefore(S, from, groups)
  if from <= 1 then return end
  for _, g in ipairs(__routes.aggregate) do
    for _, step in ipairs(g.steps) do
      local hidden = false
      for _, guard in ipairs(step.guards or {}) do
        if guard.kind == "group" and not groups then hidden = true end
      end
      for _, e in ipairs(hidden and {} or step.elements) do
        local l = e.questId and questLevel(e.questId)
        if l and l < from then S.done[e.questId] = true end
      end
    end
  end
end

local function buildTurninTop(steps)
  local turninTop = {}
  local function indexTurnin(step, top)
    for _, e in ipairs(step.elements) do
      if e.kind == "turnin" and e.questId and top and (turninTop[e.questId] or -1) < top then
        turninTop[e.questId] = top
      end
    end
  end
  if steps then
    for _, step in ipairs(steps) do
      indexTurnin(step, step.top)
    end
  else
    for _, g in ipairs(__routes.aggregate) do
      for _, step in ipairs(g.steps) do
        indexTurnin(step, g.to)
      end
    end
  end
  return turninTop
end

local function makeBenchState(S, ctx, spec, objectives, knows, logged)
  local state = {
    Done = function(_, q) return S.done[q] == true end,
    InLog = function(_, q) return S.inLog[q] == true end,
    Complete = function(_, q) return S.complete[q] == true end,
    Objective = function(_, q, i) return S.complete[q] == true or (S.obj[q] and S.obj[q][i]) == true end,
    Objectives = function(_, q) return #objectives(q) end,
    Level = function() return S.level end,
    Xp = function() return S.into, NEED[S.level] or 1 end,
    QuestLevel = function(_, q) return questLevel(q) end,
    RequiredLevel = function(_, q)
      local i = E.info(q)
      return i and tonumber(i.requiredLevel)
    end,
    Gray = function(_, q) return Rules.IsGray(nil, questLevel(q), S.level) end,
    GrayAt = function(_, q, level) return Rules.IsGray(nil, questLevel(q), level) end,
    GroupQuests = function() return spec.groups == true end,
    MapId = function() return ctx.uiMapId end,
  }
  if OPT.holds or OPT.pace then api.KnownSpell = knows end
  if OPT.holds then state.Held = own.Held end
  if OPT.chains or OPT.logLimit then
    state.Waits = function(self, q)
      if OPT.logLimit and logged() >= OPT.logLimit then return { full = true } end
      return OPT.chains and own.Waits(self, q) or nil
    end
  end
  return state
end

local function collectOrphans(S, toLevel)
  local orphans = {}
  for q in pairs(S.inLog) do
    if S.acceptedAt[q] < toLevel - 1 then orphans[#orphans + 1] = q end
  end
  table.sort(orphans)
  return orphans
end

local function run(spec)
  E.setClass(spec.class)
  local ctx = {
    class = spec.class,
    race = spec.race,
    faction = __faction,
    game = "FOREVER",
    gender = "MALE",
    locale = "enUS",
    variant = "standard",
    mode = "fast",
    skipped = {},
  }
  local S = { done = {}, inLog = {}, complete = {}, obj = {}, level = spec.from, into = 0, acceptedAt = {} }
  E.log.done, E.log.inLog, E.log.complete, E.log.objDone = S.done, S.inLog, S.complete, S.obj
  local function objectives(q)
    local i = E.info(q)
    return i and i.objectives or {}
  end
  local function knows(spellId)
    local level = KNOWN[spec.class] and KNOWN[spec.class][spellId]
    return level ~= nil and S.level >= level
  end
  local function logged()
    local n = 0
    for _ in pairs(S.inLog) do
      n = n + 1
    end
    return n
  end
  local state = makeBenchState(S, ctx, spec, objectives, knows, logged)
  ctx.state = state
  local steps, source
  local c = {}
  for k, v in pairs(ctx) do
    c[k] = v
  end
  c.level = 1
  local chain = Port.Chain(__routes.route, c)
  spec.startMap = spec.startMap or findStartMap(chain)
  if spec.source == "route" then
    steps = chain
  else
    source = ns.SourceAdapters.Aggregate.provides.RouteSource
    ns.GeneratedAggregate = { factions = { [__faction] = __routes.aggregate } }
  end
  seedDoneBefore(S, spec.from, spec.groups)

  local out = {
    levels = {},
    quests = {},
    trace = {},
    ended = nil,
    iterations = 0,
    startMap = spec.startMap,
    skipped = {},
    fullest = 0,
  }
  local turninTop = buildTurninTop(steps)
  local function at(level)
    out.levels[level] = out.levels[level]
      or {
        seconds = 0,
        travel = 0,
        work = 0,
        quest = 0,
        kill = 0,
        grind = 0,
        grindSeconds = 0,
        turnins = 0,
        stops = 0,
        zones = 0,
        crossings = 0,
        held = 0,
        flights = 0,
        accepts = 0,
        overHold = 0,
        overSolo = 0,
        deaths = 0,
        death = 0,
      }
    return out.levels[level]
  end
  local function gain(n, field)
    n = math.floor(n)
    while n > 0 and S.level < spec.to do
      local room = NEED[S.level] - S.into
      local take = math.min(n, room)
      local l = at(S.level)
      l[field] = l[field] + take
      S.into, n = S.into + take, n - take
      if S.into >= NEED[S.level] then
        S.level, S.into = S.level + 1, 0
      end
    end
  end
  local spent = { travel = 0, work = 0, grindSeconds = 0, death = 0 }
  local function spend(seconds, field)
    local l = at(S.level)
    l.seconds = l.seconds + seconds
    l[field] = l[field] + seconds
    spent[field] = spent[field] + seconds
  end

  local here, zone, known, lastStop = nil, nil, {}, nil
  local function learn(w)
    for i, m in ipairs(flightMasters()) do
      if not known[i] and m.world.inst == w.inst and yards(m.world, w) <= M.learnYards then known[i] = true end
    end
  end
  local function nearestKnown(w)
    local best, d
    for i, m in ipairs(flightMasters()) do
      local y = known[i] and yards(m.world, w)
      if y and (not d or y < d) then
        best, d = m, y
      end
    end
    return best, d
  end
  local function leg(y)
    if not OPT.pace then return y / WALK end
    local riding = S.level >= M.mountLevel
    local swiftness = 0
    for _, level in ipairs(M.swiftnessLevels) do
      if S.level >= level then swiftness = swiftness + 1 end
    end
    local who = {
      knows = knows,
      riding = riding and M.riding or 0,
      mounts = riding and { { type = M.mountType } } or {},
      faction = __faction,
      swiftness = swiftness,
    }
    return Pace.Seconds(y, Pace.Speed(who, WALK), WALK, nil, Pace.BUILDS[spec.race])
  end
  local function travel(w)
    if not here then return 0, false, false end
    if here.inst ~= w.inst then return M.crossingSeconds, true, false end
    local d = yards(here, w)
    local best, flew = leg(d), false
    local far = d >= FLY_FROM
    if OPT.pace then far = best >= FLY_FROM / WALK end
    if far then
      local from, a = nearestKnown(here)
      local to, b = nearestKnown(w)
      if from and to and from ~= to then
        local s = (OPT.pace and leg(a) + leg(b) or (a + b) / WALK) + Flights.Seconds(from, to)
        if s < best then
          best, flew = s, true
        end
      end
    end
    return best, false, flew
  end
  local function nearest(places)
    local best, bw, bs
    for _, p in ipairs(places) do
      local w = E.worldOf(p)
      if w then
        local s = travel(w)
        if not bs or s < bs then
          best, bw, bs = p, w, s
        end
      end
    end
    return best, bw
  end
  local function moveTo(places)
    local p, w = nearest(places)
    if not w then return 0 end
    local seconds, crossed, flew = travel(w)
    spend(seconds, "travel")
    local l = at(S.level)
    if crossed then l.crossings = l.crossings + 1 end
    if flew then l.flights = l.flights + 1 end
    local z = api.MapZone(p.uiMapId) or p.uiMapId
    if zone and z ~= zone then l.zones = l.zones + 1 end
    zone, here = z, w
    learn(w)
    return seconds
  end
  local look = {
    mob = function(npcId) return ns.Mobs and ns.Mobs:Mob(npcId) end,
    dropRate = function(itemId, npcId)
      local a = ns.Sources:Ask("QuestSource", "DropRate", itemId, npcId)
      return a and a.value
    end,
  }
  local record = {}
  local function questRow(q)
    record[q] = record[q] or { questId = q, seconds = 0, xp = 0 }
    return record[q]
  end
  local function risk(q, o, count, seconds)
    local i = E.info(q)
    if not (KILL[o.kind] and o.npcs and #o.npcs > 0) or math.floor((i.special or 0) / NEEDS_EVENT) % 2 == 1 then
      return
    end
    local worst = Threat.Objective({ npcs = o.npcs, need = o.required or count, points = o.points, mobs = o.mobs }, {
      level = S.level,
      faction = __faction,
      source = ns.Mobs,
      size = api.MapSize,
      spawns = function(_, npcId) return ns.Mobs:Spawns(npcId) end,
    })
    local solo = Threat.SOLO_MAX * Threat.TankShare(spec.class, knows)
    if not worst or worst.score <= solo then return end
    local kin = 1
    for _, a in ipairs(worst.pull.adds) do
      if a.mob.id == worst.pull.target.id then kin = kin + 1 end
    end
    local pulls = worst.input.unique and 1
      or math.max(1, math.ceil(seconds / Fill.KillSeconds(worst.pull.target.maxLevel, S.level) / kin))
    local l = at(S.level)
    local deaths = pulls * M.deathShare * (1 - solo / worst.score)
    l.overSolo, l.deaths = l.overSolo + pulls, l.deaths + deaths
    if worst.score > solo * Port.Goal(ns.Plan:Goal()).holdShare then l.overHold = l.overHold + pulls end
    out.risks = out.risks or {}
    out.risks[#out.risks + 1] = { questId = q, level = S.level, score = worst.score, pulls = pulls, deaths = deaths }
    if OPT.deathSeconds then spend(deaths * OPT.deathSeconds, "death") end
  end
  local function doObjective(q, i, o, places)
    local r = questRow(q)
    r.seconds = r.seconds + moveTo(#places > 0 and places or objectivePlaces(o))
    local named = __counts[q] and o.name and __counts[q][string.lower(o.name)]
    local s, xp = Fill.Work(o, o.count or named or Fill.COUNT, { look = look, ctx = { level = S.level } })
    if s > M.objectiveCap then
      s, xp = M.objectiveCap, xp * M.objectiveCap / s
    end
    risk(q, o, o.count or named or Fill.COUNT, s)
    spend(s, "work")
    r.seconds, r.xp = r.seconds + s, r.xp + xp
    gain(xp, "kill")
    S.obj[q] = S.obj[q] or {}
    S.obj[q][i] = true
  end
  local function finishObjectives(q, places)
    local list = objectives(q)
    for i, o in ipairs(list) do
      if not (S.obj[q] and S.obj[q][i]) then doObjective(q, i, o, places) end
    end
    S.complete[q] = true
  end
  local function talk(q, places, fallback, turnin)
    local r = questRow(q)
    local before = here
    r.seconds = r.seconds + moveTo(#places > 0 and places or fallback)
    spend(M.talkSeconds, "work")
    r.seconds = r.seconds + M.talkSeconds
    if turnin then
      local same = lastStop and before and here and yards(lastStop, here) and yards(lastStop, here) <= M.stopYards
      if not same then at(S.level).stops = at(S.level).stops + 1 end
      lastStop = here
    end
  end
  local function grindTo(e)
    local function short()
      if S.level > e.level then return 0 end
      local need = NEED[S.level]
      local target
      if e.xp == nil then
        target = S.level < e.level and need or 0
      elseif e.xp < 0 then
        target = S.level < e.level - 1 and need or (S.level == e.level - 1 and need + e.xp or 0)
      elseif e.xp < 1 then
        target = S.level < e.level and need or math.floor(e.xp * need)
      else
        target = S.level < e.level and need or e.xp
      end
      return math.max(0, target - S.into)
    end
    local guard = 0
    while short() > 0 and S.level < spec.to and guard < 80 do
      guard = guard + 1
      local each = Fill.MobXp(S.level, S.level, "normal")
      local n = short()
      spend(n / each * Fill.KillSeconds(S.level, S.level), "grindSeconds")
      gain(n, "grind")
    end
  end

  local lastKey, repeats = nil, 0
  local function nextElement(step)
    for _, x in ipairs(step.elements) do
      local st = Port.Element(x, ctx, state)
      if st == "open" or (st == "unfinished" and not x.skipIfIncomplete) then return x end
    end
    return nil
  end
  local function playAccept(step, q, info, places)
    local a = E.holds and E.holds:Assess(q, S.level)
    if a and a.held then at(S.level).held = at(S.level).held + 1 end
    at(S.level).accepts = at(S.level).accepts + 1
    if turninTop[q] and step.first and turninTop[q] < step.first then out.skipped[#out.skipped + 1] = q end
    talk(q, places, info and (info.starts or npcPlaces(info.starters)) or {}, false)
    S.inLog[q] = true
    S.acceptedAt[q] = S.level
    out.fullest = math.max(out.fullest, logged())
  end
  local function playComplete(q, e, places)
    local list = objectives(q)
    if not (e.objective and list[e.objective]) then
      finishObjectives(q, places)
      return
    end
    doObjective(q, e.objective, list[e.objective], places)
    for i = 1, #list do
      if not (S.obj[q] and S.obj[q][i]) then return end
    end
    S.complete[q] = true
  end
  local function playTurnin(q, info, places)
    if not S.complete[q] then finishObjectives(q, {}) end
    local reward = Rules.Xp(baseXp(q), questLevel(q), S.level)
    talk(q, places, info and (info.ends or npcPlaces(info.finishers)) or {}, true)
    local r = questRow(q)
    r.xp, r.level, r.reward = r.xp + reward, S.level, reward
    out.quests[#out.quests + 1] = r
    at(S.level).turnins = at(S.level).turnins + 1
    gain(reward, "quest")
    S.done[q], S.inLog[q], S.complete[q] = true, nil, nil
  end
  local function playStep(step)
    local e = nextElement(step)
    if not e then return false end
    local key = tostring(step.id) .. ":" .. e.kind .. ":" .. tostring(e.questId) .. ":" .. tostring(e.objective)
    repeats = key == lastKey and repeats + 1 or 0
    lastKey = key
    if repeats > 3 then
      out.stuck = key
      return false
    end
    local q, info = e.questId, e.questId and E.info(e.questId)
    local places = stepPlaces(step)
    if e.kind == "xp" then
      grindTo(e)
    elseif e.kind == "accept" then
      playAccept(step, q, info, places)
    elseif e.kind == "complete" then
      playComplete(q, e, places)
    elseif e.kind == "turnin" then
      playTurnin(q, info, places)
    end
    out.trace[#out.trace + 1] = {
      step = step.id,
      kind = e.kind,
      questId = q,
      level = S.level,
      zone = zone,
      travel = math.floor(spent.travel),
      work = math.floor(spent.work + spent.grindSeconds),
    }
    spent.travel, spent.work, spent.grindSeconds = 0, 0, 0
    return true
  end
  while S.level < spec.to and out.iterations < 30000 do
    out.iterations = out.iterations + 1
    ctx.level, ctx.uiMapId = S.level, zone or spec.startMap
    if here then
      ctx.x, ctx.y = api.WorldToMap(here.inst, here.x, here.y, zone)
    end
    if OPT.holds then E.log.level = S.level end
    local list = steps or source:StepsFor(ctx)
    local step = Port.Current(list, ctx, state)
    if step then
      if not playStep(step) then break end
    else
      out.ended = out.ended or S.level
      if not own and not OPT.logLimit then
        grindTo({ level = spec.to })
        break
      end
      grindTo({ level = S.level + 1 })
    end
  end
  out.level, out.into = S.level, S.into
  out.orphans = collectOrphans(S, spec.to)
  return out
end

local results = {}
for i, spec in ipairs(__runs) do
  results[i] = run(spec)
end
__bench = results
