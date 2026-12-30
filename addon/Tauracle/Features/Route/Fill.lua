local _, ns = ...

local Fill = {}

Fill.KILL_SECONDS = 35
Fill.ITEM_KILLS = 2
Fill.OBJECT_SECONDS = 20
Fill.COUNT = 8
Fill.GRIND_YARDS = 300
Fill.LIST = 5
Fill.TTL = 10
Fill.MARGIN = 1.1
Fill.BASIS = {
  mobXp = "measured: 5 * level + 45, +5% a level above; below, (5 * mob + 45) * (1 - levels below / zero difference); to the nearest, "
    .. "halves to the even number (Turok's chat log, 2026-11-19 to 2026-12-13: 17 mob and player level pairs at 24-28, mobs 5 below "
    .. "to 2 above). UNVERIFIED: the zero differences and gray levels outside 20-29, the stop at 4 above, and the elite double; "
    .. "check: node tools/calibrate.mjs at other levels",
  rested = "measured: every solo kill paid twice Fill.MobXp until the client said You are no longer rested (Turok, 2026-11-19 and "
    .. "2026-12-03), then exactly Fill.MobXp; the kill line names no bonus. UNVERIFIED: that the client's pool counts the "
    .. "doubled experience, bonus included; check: pool in two kill-xp entries that follow each other",
  kill = "judgment: about 20 seconds to kill an even normal mob and 15 to recover and reach the next; tune from the leveling tracker",
  killLevel = "judgment, UNVERIFIED on Forever: a mob below the player dies faster and needs less recovery, both by its "
    .. "level over the player's squared (health and damage both grow with level), never under a quarter; owner 2026-12-06: "
    .. "level-19 Naga at 28 went down in moments. Tune from kill times the leveling tracker records",
  item = "judgment: half the mobs drop a quest item when the data has no drop rate",
  object = "judgment: 20 seconds to reach and loot one quest object",
  count = "data first: the store's required amount (o.required, Sources/Quests/Port.lua); judgment: an objective the store "
    .. "names no amount for asks for about 8",
  guard = "judgment, UNVERIFIED on Forever: an object, or an item only objects hold, is looted after the pull standing over "
    .. "it (Threat.Standing, at up to Threat.MAX_SPOTS of its spots, the median "
    .. "spot's pull); a pull over the threat hold's limit (ThreatHolds:Max, the goal's and class's) leaves the quest out, "
    .. "as a hold does a kill, and a lighter pull is killed for each pickup, each mob taking as much longer as Threat.Health "
    .. "gives its rank and its levels above the player, with Threat.Warning on the stop. Check: stand at the object and "
    .. "count what aggroes",
  grind = "judgment: the mobs within 300 yards are the ones a player grinds without traveling",
  camp = "judgment: away from a guide's spot the camp is the one whose trip and grind to the target take the fewest minutes, in the "
    .. "player's zone or a zone whose guide spans his level on his continent; one creature the store lists at several points "
    .. "(data/overrides/mobs.json alone) stands at one",
  rares = "judgment: a rare or rare elite that still gives experience, listed within 300 yards of the camp's point, is named "
    .. "with the camp: it is one creature, so it is no part of the grind, but it may be up when the player arrives; the two "
    .. "nearest are named and the rest counted, so the step line stays one camp and two names long",
  list = "judgment: five quests fit the step frame's hover",
  margin = "judgment: both rates are estimates (mob experience and kill time UNVERIFIED on Forever), so a quest beats "
    .. "grinding only by a tenth or more; a quest within the estimates' noise is no reason to leave the grind",
  ttl = "judgment: a plan is reused for 10 seconds while the step, level, quest log, choices and 100-yard square stay",
  work = "RoutePort.REALIGN_WORK: a minute at each quest giver",
  reach = "RoutePort.REALIGN_FAR: a quest whose first place is more than a quarter hour away is not nearby",
  band = "the walk's own bounds: quests below the gray range or more than RoutePort.REALIGN_RED above are left (RoutePort.Element)",
}

local ZERO_DIFFERENCE = {
  { 7, 5 },
  { 9, 6 },
  { 11, 7 },
  { 15, 8 },
  { 19, 9 },
  { 29, 11 },
  { 39, 12 },
  { 44, 13 },
  { 49, 14 },
  { 54, 15 },
  { 59, 16 },
}
local ELITE = { elite = true, rareelite = true, boss = true }

local function zeroDifference(level)
  for _, row in ipairs(ZERO_DIFFERENCE) do
    if level <= row[1] then return row[2] end
  end
  return 17
end

local function grayLevel(level)
  if level <= 5 then return 0 end
  if level < 40 then return level - math.floor(level / 10) - 5 end
  if level < 60 then return level - math.floor(level / 5) - 1 end
  return 48
end

function Fill.MobXp(mobLevel, level, rank)
  if not mobLevel or mobLevel <= grayLevel(level) then return 0 end
  local xp
  if mobLevel >= level then
    xp = (5 * level + 45) * (20 + math.min(mobLevel - level, 4)) / 20
  else
    local zero = zeroDifference(level)
    xp = math.max(0, (5 * mobLevel + 45) * (zero - level + mobLevel) / zero)
  end
  if ELITE[rank] then xp = xp * 2 end
  local whole = math.floor(xp)
  if xp - whole > 0.5 or (xp - whole == 0.5 and whole % 2 == 1) then whole = whole + 1 end
  return whole
end

Fill.LONG_KILLS = 40

function Fill.LongGrind(toGo, level) return toGo > Fill.LONG_KILLS * Fill.MobXp(level, level, "normal") end

function Fill.Rested(kills, pool) return kills + math.min(kills, (pool or 0) / 2) end

local function grindMinutes(rate, pool, toGo) return (toGo - math.min(pool, toGo) / 2) / rate end

function Fill.RestedMinutes(rate, pool, toGo) return grindMinutes(rate, pool or 0, toGo) end

function Fill.RestedRate(rate, pool, toGo)
  if not toGo or toGo <= 0 then return rate end
  return toGo / grindMinutes(rate, pool or 0, toGo)
end

function Fill.Bar(rate, pool, toGo, c)
  pool = pool or 0
  local total = math.max(toGo or 0, c.xp)
  local left = pool - 2 * math.min(c.fought, pool / 2)
  return c.xp / (grindMinutes(rate, pool, total) - grindMinutes(rate, left, total - c.xp))
end

local function meanLevel(m) return math.floor(((m.minLevel or m.maxLevel or 0) + (m.maxLevel or m.minLevel or 0)) / 2) end

function Fill.KillSeconds(mobLevel, level, base)
  base = base or Fill.KILL_SECONDS
  if not (mobLevel and level and mobLevel > 0 and mobLevel < level) then return base end
  return base * math.max(0.25, (mobLevel / level) ^ 2)
end

local function guardSeconds(m, level, base)
  return Fill.KillSeconds(meanLevel(m), level, base)
    * ns.Threat.Health({ rank = m.rank, level = math.max(level, meanLevel(m)) }, level)
end

local function guardMax() return ns.ThreatHolds and ns.ThreatHolds:Max() or ns.Threat.SOLO_MAX end

Fill.LEVEL_SPAN = 5

local function soloable(m, level)
  local T = ns.Threat
  local low, high = m.minLevel or m.maxLevel or 0, m.maxLevel or m.minLevel or 0
  return not T
    or T.Score({ { level = high - low <= Fill.LEVEL_SPAN and high or meanLevel(m), rank = m.rank } }, level)
      <= T.SOLO_MAX
end

local OTHER_SIDE = { Horde = "Alliance", Alliance = "Horde" }
local function hostile(m, faction) return m ~= nil and m.react ~= nil and m.react[faction] == "hostile" end
local function townsfolk(m, faction) return m.react[OTHER_SIDE[faction]] == "friendly" end
local function grindable(m, faction, level)
  return not townsfolk(m, faction) and (m.rank or "normal") == "normal" and soloable(m, level)
end

function Fill.EvenRate(level, base)
  return Fill.MobXp(level, level, "normal") * 60 / Fill.KillSeconds(level, level, base)
end

function Fill.GrindRate(spawns, input)
  local total, seconds, count = 0, 0, 0
  for _, s in ipairs(spawns or {}) do
    local m = input.mob(s.npcId)
    local xp = hostile(m, input.faction)
        and grindable(m, input.faction, input.level)
        and Fill.MobXp(meanLevel(m), input.level, m.rank)
      or 0
    if xp > 0 then
      total, count = total + xp, count + 1
      seconds = seconds + guardSeconds(m, input.level, input.killSeconds)
    end
  end
  if count == 0 then return nil end
  return math.floor(total * 60 / seconds), count
end

function Fill.GrindAt(input)
  local source, uiMapId, x, y = input.source, input.uiMapId, input.x, input.y
  if not (source and uiMapId and x and y) then return nil end
  local w, h = input.size(uiMapId)
  if not (w and h) then return nil end
  local spawns = source:Near(uiMapId, x, y, Fill.GRIND_YARDS / w, Fill.GRIND_YARDS / h)
  return Fill.GrindRate(spawns, {
    level = input.level,
    faction = input.faction,
    killSeconds = input.killSeconds,
    mob = function(npcId) return source:Mob(npcId) end,
  })
end

Fill.RESPAWN_SECONDS, Fill.CAMP_SPAWNS, Fill.CAMPS_TRIED, Fill.WALK_SPEED, Fill.RARES_NAMED = 300, 8, 12, 7, 2

local RARE = { rare = true, rareelite = true }

local function raresBeside(input, point, w, h)
  local reach, out, seen = Fill.GRIND_YARDS, {}, {}
  for _, s in ipairs(input.source:Near(point.uiMapId, point.x, point.y, reach / w, reach / h) or {}) do
    local m = input.source:Mob(s.npcId)
    local d = ((s.x - point.x) * w) ^ 2 + ((s.y - point.y) * h) ^ 2
    if
      d <= reach ^ 2
      and hostile(m, input.faction)
      and RARE[m.rank]
      and (not ns.Threat or m.maxLevel < ns.Threat.UNKNOWN_LEVEL)
      and Fill.MobXp(meanLevel(m), input.level, m.rank) > 0
    then
      local r = seen[s.npcId]
      if not r then
        r = { name = m.name, level = m.maxLevel, rank = m.rank, d = d }
        seen[s.npcId], out[#out + 1] = r, r
      elseif d < r.d then
        r.d = d
      end
    end
  end
  table.sort(out, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    return a.name < b.name
  end)
  for _, r in ipairs(out) do
    r.d = nil
  end
  return out
end

local function campMob(m, input)
  local faction, level = input.faction, input.level
  if not hostile(m, faction) then return false end
  local worth = Fill.MobXp(meanLevel(m), level, m.rank)
  if worth > 0 and grindable(m, faction, level) then
    return { mob = m, xp = worth, seconds = guardSeconds(m, level, input.killSeconds) }
  end
  return { mob = m, xp = 0, deadly = not soloable(m, level) or (worth > 0 and (townsfolk(m, faction) or ELITE[m.rank])) }
end

local function collectCampBuckets(source, uiMapId, w, h, input)
  local camps, list, mobs = {}, {}, {}
  for _, s in ipairs(w and h and source:Near(uiMapId, 0.5, 0.5, 0.5, 0.5) or {}) do
    local known = mobs[s.npcId]
    if known == nil then
      known = campMob(source:Mob(s.npcId), input)
      mobs[s.npcId] = known
    end
    if known then
      local m = known.mob
      local key = math.floor(s.x * w / Fill.GRIND_YARDS) .. ":" .. math.floor(s.y * h / Fill.GRIND_YARDS)
      local c = camps[key]
      if not c then
        c = { xp = 0, seconds = 0, spots = {}, names = {} }
        camps[key], list[#list + 1] = c, c
      end
      if known.xp > 0 then
        c.xp, c.seconds = c.xp + known.xp, c.seconds + known.seconds
        c.spots[#c.spots + 1] = s
        local n = c.names[m.name] or { name = m.name, n = 0, min = m.minLevel, max = m.maxLevel, spots = {} }
        c.names[m.name], n.n, n.spots[#n.spots + 1] = n, n.n + 1, s
      elseif known.deadly then
        c.deadly = true
      end
    end
  end
  return list
end

local function scoreCamp(c, w, h, input)
  local x, y = 0, 0
  for _, s in ipairs(c.spots) do
    x, y = x + s.x / #c.spots, y + s.y / #c.spots
  end
  c.top = {}
  for _, n in pairs(c.names) do
    c.top[#c.top + 1] = n
  end
  table.sort(c.top, function(a, b)
    if a.n ~= b.n then return a.n > b.n end
    return a.name < b.name
  end)
  local least
  for _, s in ipairs(c.top[1].spots) do
    local d = ((s.x - x) * w) ^ 2 + ((s.y - y) * h) ^ 2
    if not least or d < least then
      least, c.x, c.y = d, s.x, s.y
    end
  end
  c.rate = math.min(c.xp * 60 / c.seconds, c.xp * 60 / Fill.RESPAWN_SECONDS)
  local away = math.sqrt(((c.x - input.x) * w) ^ 2 + ((c.y - input.y) * h) ^ 2)
  c.minutes = away / Fill.WALK_SPEED / 60 + grindMinutes(c.rate, input.rested or 0, input.toGo)
end

local function formatCamp(c, point, input, w, h)
  local top, second = c.top[1], c.top[2]
  local camp = {
    point = point,
    name = top.name,
    min = top.min,
    max = top.max,
    each = c.xp / #c.spots,
    rate = c.rate,
    grind = input.toGo / c.rate,
    rares = raresBeside(input, point, w, h),
  }
  if second and top.n * 2 <= #c.spots then
    camp.name = top.name .. " and " .. second.name
    camp.min, camp.max =
      math.min(top.min or second.min, second.min or top.min), math.max(top.max or second.max, second.max or top.max)
  end
  return camp
end

function Fill.GrindCamp(input)
  local uiMapId = input.uiMapId
  local w, h = input.size(uiMapId)
  local open = {}
  for _, c in ipairs(collectCampBuckets(input.source, uiMapId, w, h, input)) do
    if #c.spots >= Fill.CAMP_SPAWNS and not c.deadly then
      scoreCamp(c, w, h, input)
      open[#open + 1] = c
    end
  end
  table.sort(open, function(a, b)
    if a.minutes ~= b.minutes then return a.minutes < b.minutes end
    return a.x < b.x
  end)
  for i = 1, math.min(Fill.CAMPS_TRIED, #open) do
    local c = open[i]
    local point = { uiMapId = uiMapId, x = c.x, y = c.y }
    if not input.risky(point) then return formatCamp(c, point, input, w, h) end
  end
  return nil
end

function Fill.KillsLeft(toGo, each, pool)
  local doubled = math.min(toGo, pool or 0)
  return math.ceil((toGo - doubled / 2) / each)
end

function Fill.Grind(step, ctx, state)
  local target
  for _, e in ipairs(step.elements or {}) do
    local status = ns.RoutePort.Element(e, ctx, state)
    if e.kind == "xp" and status == "open" then
      target = target or e
    elseif status == "open" or status == "unfinished" then
      return nil
    end
  end
  if not target then return nil end
  local now = state:Level()
  local into, needed = state:Xp()
  local level, xp, rest = target.level, target.xp, (needed or 0) - (into or 0)
  local toGo, need
  if xp == nil then
    toGo, need = rest, "needs level " .. level
  elseif xp < 0 then
    toGo, need = rest + xp, string.format("needs to be %d xp short of %d", -xp, level)
  else
    local amount = (xp < 1) and math.floor(xp * (needed or 0)) or xp
    toGo = now >= level and amount - (into or 0) or rest + amount
    need = (xp < 1) and string.format("needs %d%% into %d", math.floor(xp * 100), level)
      or string.format("needs %d xp into %d", xp, level)
  end
  return {
    level = level,
    xp = xp,
    toGo = math.max(0, toGo),
    need = need,
    firstTo = level > now + 1 and string.format("%d to level %d", rest, now + 1) or nil,
  }
end

local function nearest(points, from, look)
  local best, bestWorld, bestYards
  for _, p in ipairs(points or {}) do
    local w = look.world(p)
    local d = w and w.inst == from.inst and (w.x - from.x) ^ 2 + (w.y - from.y) ^ 2
    if d and (not bestYards or d < bestYards) then
      best, bestWorld, bestYards = p, w, d
    end
  end
  local seconds = best and look.travel(from, bestWorld)
  if not seconds then return nil end
  return best, bestWorld, seconds
end

local function addPoints(out, rows)
  for _, row in ipairs(rows or {}) do
    for _, p in ipairs(row.points or {}) do
      out[#out + 1] = p
    end
  end
  return out
end

local function placesOf(o) return addPoints(addPoints(addPoints({}, { o }), o.mobs), o.objects) end

local function bestDrop(o, look)
  local npc, best
  for _, id in ipairs(o.npcs or {}) do
    local rate = look.dropRate and o.id and look.dropRate(o.id, id)
    if rate and rate > 0 and (not best or rate > best) then
      npc, best = id, rate
    end
  end
  return npc, best
end

local function guardSpots(o)
  if o.kind == "object" then return o.points or {} end
  if o.kind ~= "item" or (o.npcs and #o.npcs > 0) or not o.objects then return {} end
  return addPoints({}, o.objects)
end

local function guardAt(p, input)
  local T, look, level = ns.Threat, input.look, input.ctx.level
  local w, h = look.size(p.uiMapId)
  if not (w and h) then return nil end
  local pull =
    T.Standing({ spot = p, width = w, height = h, level = level, faction = input.ctx.faction, source = look.source })
  if not pull then return { score = 0, mobs = {} } end
  local mobs = { pull.target }
  for _, a in ipairs(pull.adds) do
    mobs[#mobs + 1] = a.mob
  end
  return { score = T.PullScore(pull, level), mobs = mobs, pull = pull }
end

function Fill.Guard(o, input)
  local look = input.look
  if not (ns.Threat and look.source and look.size) then return nil end
  local found = {}
  for n, p in ipairs(guardSpots(o)) do
    if n > ns.Threat.MAX_SPOTS then break end
    found[#found + 1] = guardAt(p, input)
  end
  if #found == 0 then return nil end
  table.sort(found, function(a, b) return a.score < b.score end)
  return found[math.ceil(#found / 2)]
end

local function objectWork(o, left, input)
  local guard = Fill.Guard(o, input)
  if guard and guard.score > guardMax() then return nil end
  local seconds, xp = Fill.OBJECT_SECONDS, 0
  for _, g in ipairs(guard and guard.mobs or {}) do
    seconds = seconds + guardSeconds(g, input.ctx.level, input.killSeconds)
    xp = xp + Fill.MobXp(meanLevel(g), input.ctx.level, g.rank)
  end
  return left * seconds, left * xp, guard
end

local function work(o, left, input)
  local look = input.look
  local npc, rate = nil, nil
  if o.kind == "item" then
    npc, rate = bestDrop(o, look)
  end
  npc = npc or (o.npcs and o.npcs[1])
  local m = npc and look.mob and look.mob(npc)
  local kill = Fill.KillSeconds(m and meanLevel(m), input.ctx.level, input.killSeconds)
  local each = m and Fill.MobXp(meanLevel(m), input.ctx.level, m.rank) or 0
  if (o.kind == "creature" or o.kind == "killcredit") and npc then return left * kill, left * each end
  if o.kind == "item" and npc then
    local kills = left * (rate and (100 / rate) or Fill.ITEM_KILLS)
    return kills * kill, kills * each
  end
  if o.kind == "item" or o.kind == "object" then return objectWork(o, left, input) end
  return ns.RoutePort.REALIGN_WORK, 0
end

function Fill.Amount(o) return o.required or o.count or Fill.COUNT end

local function objectiveJobs(q, kind, info, look)
  local progress = kind == "complete" and look.progress and look.progress(q) or {}
  local places, jobs = {}, {}
  for i, o in ipairs(info.objectives or {}) do
    local left = kind == "complete" and progress[i] and progress[i].left or (kind == "accept" and Fill.Amount(o)) or 0
    if left > 0 then
      jobs[#jobs + 1] = { o = o, left = left }
      for _, p in ipairs(placesOf(o)) do
        places[#places + 1] = p
      end
    end
  end
  return places, jobs
end

local function sumJobsWork(jobs, input)
  local seconds, fought, worst = 0, 0, nil
  for _, j in ipairs(jobs) do
    local s, kills, guard = work(j.o, j.left, input)
    if not s then return nil end
    if guard and guard.pull and (not worst or guard.score > worst.score) then worst = guard end
    seconds, fought = seconds + s, fought + kills
  end
  return seconds, fought, worst
end

local function adjustDetourSeconds(seconds, moved, here, input, look)
  local back = input.back and look.travel(here, input.back)
  local direct = back and look.travel(input.player, input.back)
  if direct then return seconds - moved + math.max(0, moved + back - direct) end
  return seconds
end

local function candidate(q, kind, info, input)
  local look, talk = input.look, ns.RoutePort.REALIGN_WORK
  local seconds, xp, first, here, moved, fought, worst = 0, look.xp(q) or 0, nil, input.player, 0, 0, nil
  if xp <= 0 or (kind == "accept" and info.startItem) then return nil end
  local function go(points)
    local p, w, s = nearest(points, here, look)
    if not p or (not first and input.reach and s > input.reach) then return false end
    seconds, here, first, moved = seconds + s, w, first or p, moved + s
    return true
  end
  if kind == "accept" then
    if not go(info.starts) then return nil end
    seconds = seconds + talk
  end
  if kind ~= "turnin" then
    local places, jobs = objectiveJobs(q, kind, info, look)
    if #jobs > 0 and not go(places) then return nil end
    local jobSec, jobFought, jobWorst = sumJobsWork(jobs, input)
    if not jobSec then return nil end
    seconds, fought, worst = seconds + jobSec, fought + jobFought, jobWorst
  end
  if not go(info.ends) then return nil end
  local plain = xp
  xp = xp + Fill.Rested(fought, input.rested)
  seconds = adjustDetourSeconds(seconds + talk, moved, here, input, look)
  return {
    questId = q,
    kind = kind,
    name = info.name or ("quest " .. q),
    xp = math.floor(xp),
    plain = plain,
    fought = fought,
    seconds = seconds,
    perMinute = xp * 60 / seconds,
    warning = worst and ns.Threat.Warning(worst.pull, input.ctx.level, input.ctx.level) or nil,
    point = first,
    zone = first and look.zone and look.zone(first.uiMapId) or nil,
  }
end

Fill.Candidate = candidate
Fill.Work = work

local function collectStepAccepts(step, ctx, state, look, seen, add)
  for _, e in ipairs(step.elements or {}) do
    local q = e.questId
    if
      e.kind == "accept"
      and q
      and not seen[q]
      and ns.RoutePort.Element(e, ctx, state) == "open"
      and ns.RoutePort.Applies(step, ctx, state)
    then
      local info = look.quest(q)
      if info and look.doable(q, info) then add(q, "accept") end
    end
  end
end

function Fill.Candidates(input)
  local ctx, state, look = input.ctx, input.state, input.look
  local level, out, seen = state:Level(), {}, {}
  local function add(q, kind)
    if seen[q] then return end
    seen[q] = true
    if
      (ctx.skipped and ctx.skipped[ns.RoutePort.Key({ elements = { { kind = kind, questId = q } } })]) or look.held(q)
    then
      return
    end
    local info = look.quest(q)
    local c = info and candidate(q, kind, info, input)
    if c then out[#out + 1] = c end
  end
  for _, q in ipairs(input.log or {}) do
    if not state:Done(q) then add(q, state:Complete(q) and "turnin" or "complete") end
  end
  local low, high = level - (input.greenRange or 5), level + ns.RoutePort.REALIGN_RED
  for _, guide in ipairs(input.guides or {}) do
    if (guide.to or level) >= low and (guide.from or level) <= high then
      for _, step in ipairs(guide.steps or {}) do
        collectStepAccepts(step, ctx, state, look, seen, add)
      end
    end
  end
  return out
end

function Fill.Plan(input, rate)
  local all = Fill.Candidates(input)
  table.sort(all, function(a, b)
    if a.perMinute ~= b.perMinute then return a.perMinute > b.perMinute end
    return a.questId < b.questId
  end)
  local better, plain, fought = {}, 0, 0
  for _, c in ipairs(all) do
    if not rate or c.perMinute > Fill.Bar(rate, input.rested, input.toGo, c) * Fill.MARGIN then
      better[#better + 1] = c
      plain, fought = plain + c.plain, fought + c.fought
    end
  end
  return {
    all = all,
    better = better,
    best = better[1],
    rate = rate and math.floor(Fill.RestedRate(rate, input.rested, input.toGo)),
    cover = math.floor(plain + Fill.Rested(fought, input.rested)),
    spot = input.back ~= nil,
  }
end

function Fill.Stop(plan, grind)
  local best = plan.best
  if not best then return nil end
  local reason = string.format(
    "%s (%s); quests cover %d xp",
    grind.need,
    grind.firstTo or string.format("%d to go", grind.toGo),
    plan.cover
  )
  local element = { kind = best.kind, questId = best.questId, text = "Instead of grinding: " .. best.name }
  local stop =
    ns.RoutePort.Inserted("tauracle:fill:" .. best.questId, "Instead of grinding", nil, reason, best.point, { element })
  local notes = {}
  for i = 1, math.min(Fill.LIST, #plan.better) do
    local c = plan.better[i]
    notes[i] = string.format(
      "%d. %s: %d xp, %d xp/min%s",
      i,
      c.name,
      c.xp,
      math.floor(c.perMinute),
      c.zone and (" (" .. c.zone .. ")") or ""
    )
  end
  local where = plan.spot and "Grinding at the guide's spot" or "Grinding here"
  notes[#notes + 1] = plan.rate and string.format("%s: about %d xp/min", where, plan.rate)
    or (where .. ": no estimate (no mob to grind nearby)")
  stop.xp, stop.zone, stop.notes, stop.warnings = best.xp, best.zone, notes, { best.warning }
  return stop
end

ns.RouteFill = Fill
ns.Boot:Step("Features\\Route\\Fill.lua")
