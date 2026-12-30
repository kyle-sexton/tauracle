local _, ns = ...

local Threat = {}

Threat.AGGRO_EVEN, Threat.AGGRO_MIN, Threat.AGGRO_MAX = 20, 5, 45
Threat.SOCIAL_YARDS = 10
Threat.LEVEL_FACTOR = 1.2
Threat.RANK = { normal = { 1, 1 }, rare = { 1.5, 1.2 }, elite = { 3, 1.5 }, rareelite = { 4.5, 1.8 }, boss = { 10, 3 } }
Threat.SOLO_MAX = 3
Threat.TANK_SHARE = 1.2
Threat.TANKS = { DRUID = { 5487, 9634 } }
Threat.WARN_SHARE = 0.75
Threat.LOOK_AHEAD = 10
Threat.SCALED_SPAN = 5
Threat.UNKNOWN_LEVEL = 9999
Threat.KILL_YARDS = 250
Threat.FARM_SHARE = 2 / 3
Threat.ZONE_DROPS = { [339] = true, [340] = true, [341] = true, [342] = true }
Threat.BASIS = {
  aggro = "the brief: about 20 yards at even level, 1 more per level the mob is above, 45 at most; the 5-yard floor is judgment; UNVERIFIED on Forever (check a mob 3+ levels up)",
  social = "UNVERIFIED on Forever: a mob of the target's family within 10 yards joins the fight",
  level = "judgment: each level up multiplies a mob's health and damage by 1.2, so one normal mob 3 up scores just under SOLO_MAX, the route's red-rule edge (RoutePort.REALIGN_RED)",
  rank = "judgment: health and damage multipliers against an even normal mob",
  solo = "judgment: two even-level normal mobs at once is the most a solo pull takes",
  tank = "judgment (owner, kyle-sexton/tauracle#25): a class that knows a tanking form or stance its TANKS row lists (data: Forever spells, Bear Form 5487 and Dire Bear Form 9634) takes 1.2 times the solo limit, a small round step: it frees a few two-mob pulls a level early (186 at 33, 1201 at 35), while Steelsnap 1131 at 28, where Turok died, stays held; UNVERIFIED on Forever (time Bear Form pulls of 2 and 3 mobs 1-3 levels up and tune it from them)",
  warn = "judgment: a pull past three quarters of SOLO_MAX is named on the step frame",
  lookAhead = "judgment: a hold further than 10 levels says skip it or bring help",
  scaled = "judgment: an NPC whose data spans more than 5 levels (a totem, minion or scaled spawn: Imp Minion 10-58) takes the level of the mob it stands by, kept within its range; UNVERIFIED on Forever (target one by a known mob)",
  friendly = "data: a kill-credit NPC the store marks friendly to the player's faction is spoken to or used, not fought",
  rare = "judgment: a rare or rare elite is one creature over all its listed spawn points, so it is no add beside a target; UNVERIFIED on Forever (visit a rare's listed points: at most one holds it)",
  standing = "judgment: what stands on a spot is the pull of the heaviest mob that reaches it; one creature listed at several points (a rare, a rare elite, a boss, a mob whose level no source knows) is likely at another, so it is neither named nor counted in any pull; a step names it past SOLO_MAX times the tank share, whatever the goal: the fast goal takes a bigger pull and is still told of it",
  kill = "judgment: a mob a step sends the player to kill once is met on the step's spot when it is listed within 250 yards of it, the distance at which a place is the objective's (tools/route-audit.mjs OBJECTIVE_YARDS): Hogger's one spawn is 160 yards from where his quest's step points; one asked for itself is one creature, while a mob asked for its drop may have its kin beside it; UNVERIFIED on Forever (walk his camps)",
  slot = "data: two NPCs listed on one spawn point, to the tenth of a percent, share that slot (the quest database puts two or more of Classic's hostile mobs on 1156 exact points); one stands there, and none where a unique target stands; UNVERIFIED on Forever (look at a shared point: one creature)",
  easiest = "judgment: an objective any of several mobs fills is done on the one with the lightest typical pull",
  farmed = "judgment: a drop several mobs carry is farmed on the easiest of them that together yield it, drop rate times how many stand, two thirds as well as the best one does (data: the quest database's rates), and judged on the hardest of those; a dropper more than 10 levels out of reach is no measure; the Silithid Searcher (0.48 of the Hive Drone for 1148) and the Mountain Yeti (0.57 of the Cave Yeti for 552) do not carry their quests alone",
  grouped = "data: a neutral mob listed as coming in groups (data/overrides/mobs.json) fights with its own kin; where the list gives a size, the whole group joins and is always told",
  cleared = "data: a quest Turok turned in himself is not held from that level on, though its pull is still named: 846 at 24, 858 at 17 (his guide addon's tracking); UNVERIFIED whether he had help (ask him)",
  arrow = "judgment: a quest is also judged on its mobs' spawns within 250 yards of the places the route guides send the player for it, and on a mob more than 10 levels above him that stands in reach of the arrow itself (one that walks past is named, not held for); it holds when either that or the typical pull is over the limit, and the line tells the pull at the arrow unless only the typical one holds it, and an objective with no mob near the arrow speaks with its typical pull; where any of several mobs counts, all of theirs near the arrow are judged together, weighed by drop rate",
  zoneDrops = "data: Forever players got the pages of The Green Hills of Stranglethorn (339 to 342) all over the vale (the store's quest pages: 1 to 6 places an item, from 24,9 to 49,4 and 27,83), so they are judged on the easiest listed, whatever the rates",
  patrol = "judgment: a patrol within 60 yards of the arrow, three times the even aggro reach, meets the player while he fights there",
}

function Threat.TankShare(class, knows)
  for _, spellId in ipairs(class and Threat.TANKS[class] or {}) do
    if knows(spellId) then return Threat.TANK_SHARE end
  end
  return 1
end

function Threat.Level(mob, near)
  if near and mob.minLevel and mob.maxLevel - mob.minLevel > Threat.SCALED_SPAN then
    return math.max(mob.minLevel, math.min(mob.maxLevel, near))
  end
  return mob.maxLevel
end

function Threat.Aggro(mobLevel, playerLevel)
  return math.max(Threat.AGGRO_MIN, math.min(Threat.AGGRO_MAX, Threat.AGGRO_EVEN + mobLevel - playerLevel))
end

local function strength(mob, playerLevel)
  local rank = Threat.RANK[mob.rank] or Threat.RANK.normal
  local scale = Threat.LEVEL_FACTOR ^ (mob.level - playerLevel)
  return rank[1] * scale, rank[2] * scale
end

function Threat.Health(mob, playerLevel) return (strength(mob, playerLevel)) end

function Threat.Score(mobs, playerLevel)
  local list = {}
  for i, m in ipairs(mobs) do
    local hp, dps = strength(m, playerLevel)
    list[i] = { hp = hp, dps = dps }
  end
  table.sort(list, function(a, b) return a.hp * b.dps < b.hp * a.dps end)
  local clock, taken = 0, 0
  for _, m in ipairs(list) do
    clock = clock + m.hp
    taken = taken + m.dps * clock
  end
  return taken
end

local function hostile(mob, faction) return mob and mob.react and mob.react[faction] == "hostile" end

local RARE = { rare = true, rareelite = true }
local RANKED_ALONE = { rare = true, rareelite = true, boss = true }

local spawnCounts = setmetatable({}, { __mode = "k" })

local function spawnCount(source, npcId)
  local known = spawnCounts[source]
  if not known then
    known = {}
    spawnCounts[source] = known
  end
  if known[npcId] == nil then known[npcId] = #(source:Spawns(npcId) or {}) end
  return known[npcId]
end

local function roams(source, npcId, mob)
  if not (source.Spawns and (RANKED_ALONE[mob.rank] or mob.maxLevel == Threat.UNKNOWN_LEVEL)) then return false end
  return spawnCount(source, npcId) > 1
end

local function slot(s) return math.floor(s.x * 1000 + 0.5) .. ":" .. math.floor(s.y * 1000 + 0.5) end

local function mapYards(a, b, w, h) return math.sqrt(((a.x - b.x) * w) ^ 2 + ((a.y - b.y) * h) ^ 2) end

local function weight(mob, level) return (Threat.RANK[mob.rank] or Threat.RANK.normal)[1] * Threat.LEVEL_FACTOR ^ level end

local function nearestOnPath(points, spot, w, h)
  local best, bx, by
  for i = 1, #points do
    local a, b = points[i], points[i + 1] or points[i]
    local ax, ay = (a.x - spot.x) * w, (a.y - spot.y) * h
    local dx, dy = (b.x - a.x) * w, (b.y - a.y) * h
    local len = dx * dx + dy * dy
    local t = len > 0 and math.max(0, math.min(1, -(ax * dx + ay * dy) / len)) or 0
    local yards = math.sqrt((ax + t * dx) ^ 2 + (ay + t * dy) ^ 2)
    if not best or yards < best then
      best, bx, by = yards, a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)
    end
  end
  return best, bx, by
end

local function patrolsNear(input)
  local spot, source, out, walks = input.spot, input.source, {}, {}
  local patrols = source.Patrols and source:Patrols(spot.uiMapId) or {}
  for _, p in ipairs(patrols) do
    local yards, x, y = nearestOnPath(p.points, spot, input.width, input.height)
    local at = yards and { npcId = p.npcId, x = x, y = y, yards = yards }
    local other = walks[p.npcId]
    if at and not (other and source.Spawns and spawnCount(source, p.npcId) == 1) then
      out[#out + 1], walks[p.npcId] = at, at
    elseif at and yards < other.yards then
      other.x, other.y, other.yards = x, y, yards
    end
  end
  return out
end

local REACH = math.max(Threat.AGGRO_MAX, Threat.SOCIAL_YARDS)

local function surroundings(input)
  local known = input.seen and input.seen[input.spot]
  if known then return known end
  local spot, source, w, h = input.spot, input.source, input.width, input.height
  known = { spawns = {}, patrols = {} }
  for i, s in ipairs(source:Near(spot.uiMapId, spot.x, spot.y, REACH / w, REACH / h) or {}) do
    known.spawns[i] = { spawn = s, yards = mapYards(s, spot, w, h), mob = source:Mob(s.npcId) }
  end
  for _, p in ipairs(patrolsNear(input)) do
    if p.yards <= REACH then
      known.patrols[#known.patrols + 1] = { spawn = p, yards = p.yards, mob = source:Mob(p.npcId), patrol = true }
    end
  end
  if input.seen then input.seen[input.spot] = known end
  return known
end

local function pullCandidates(near, target, input)
  local itself, itselfYards
  local found, present = {}, { [input.target] = true }
  for i, f in ipairs(near.spawns) do
    if f.spawn.npcId == input.target and (not itselfYards or f.yards < itselfYards) then
      itself, itselfYards = f.spawn, f.yards
    end
    found[i] = f
    if f.mob and f.yards <= Threat.Aggro(Threat.Level(f.mob, target.maxLevel), input.level) then
      present[f.spawn.npcId] = true
    end
  end
  for _, p in ipairs(near.patrols) do
    if not present[p.spawn.npcId] then found[#found + 1] = p end
  end
  return found, itself
end

local function countedAdd(f, itself, target, input)
  local s = f.spawn
  local mob = s.npcId == input.target and target or f.mob
  if s == itself or (input.unique and s.npcId == input.target) then return nil end
  if not (hostile(mob, input.faction) or (s.npcId == input.target and mob.grouped)) then return nil end
  if RARE[mob.rank] or roams(input.source, s.npcId, mob) then return nil end
  local inAggro = f.yards <= Threat.Aggro(Threat.Level(mob, target.maxLevel), input.level)
  local inSocial = f.yards <= Threat.SOCIAL_YARDS and mob.family == target.family
  return (inAggro or inSocial) and mob or nil
end

local function recordAdd(adds, slots, f, mob, target)
  local s = f.spawn
  local add = { mob = mob, x = s.x, y = s.y, yards = f.yards }
  local key = not f.patrol and slot(s) or nil
  local held = key and slots[key]
  if not key or held == nil then
    adds[#adds + 1] = add
    if key then slots[key] = add end
  elseif
    held
    and weight(mob, Threat.Level(mob, target.maxLevel)) > weight(held.mob, Threat.Level(held.mob, target.maxLevel))
  then
    held.mob = mob
  end
end

local function fillGrouped(adds, target, spot)
  local kin = 1
  for _, a in ipairs(adds) do
    if a.mob == target then kin = kin + 1 end
  end
  for _ = kin + 1, tonumber(target.grouped) or 0 do
    adds[#adds + 1] = { mob = target, x = spot.x, y = spot.y, yards = 0 }
  end
end

function Threat.Pull(input)
  local target = input.source:Mob(input.target)
  if not target or (target.react and target.react[input.faction] == "friendly") then return nil end
  if input.at and input.at ~= target.maxLevel then
    target = setmetatable({ minLevel = input.at, maxLevel = input.at }, { __index = target })
  end
  local found, itself = pullCandidates(surroundings(input), target, input)
  local adds, slots = {}, { [itself and slot(itself) or ""] = false }
  for _, f in ipairs(found) do
    if input.unique and f.spawn.npcId == input.target and not f.patrol then slots[slot(f.spawn)] = false end
  end
  for _, f in ipairs(found) do
    local mob = countedAdd(f, itself, target, input)
    if mob then recordAdd(adds, slots, f, mob, target) end
  end
  fillGrouped(adds, target, input.spot)
  table.sort(adds, function(a, b) return a.yards < b.yards end)
  return { target = target, adds = adds }
end

function Threat.Standing(input)
  local source, spot, w, h, level = input.source, input.spot, input.width, input.height, input.level
  local npc, heaviest, stands, asked
  local function consider(npcId, yards, target)
    local mob = source:Mob(npcId)
    local at = mob and Threat.Level(mob, level)
    if not hostile(mob, input.faction) or yards > Threat.Aggro(at, level) then return end
    local heavy = weight(mob, at)
    if heaviest and heavy <= heaviest then return end
    if not target and roams(source, npcId, mob) then return end
    npc, heaviest, stands, asked = npcId, heavy, at, target
  end
  for _, t in ipairs(source.Spawns and input.targets or {}) do
    for _, s in ipairs(source:Spawns(t.npcId) or {}) do
      if s.uiMapId == spot.uiMapId and mapYards(s, spot, w, h) <= Threat.KILL_YARDS then consider(t.npcId, 0, t) end
    end
  end
  for _, s in ipairs(source:Near(spot.uiMapId, spot.x, spot.y, Threat.AGGRO_MAX / w, Threat.AGGRO_MAX / h) or {}) do
    consider(s.npcId, mapYards(s, spot, w, h))
  end
  for _, p in ipairs(input.still and {} or patrolsNear(input)) do
    consider(p.npcId, p.yards)
  end
  return npc
      and Threat.Pull({
        target = npc,
        at = stands,
        unique = asked and asked.alone,
        spot = spot,
        width = w,
        height = h,
        level = level,
        faction = input.faction,
        source = source,
        seen = input.seen,
      })
    or nil
end

function Threat.PatrolNear(input, reach)
  local best, yards, heaviest, seen, others = nil, nil, nil, {}, {}
  for _, p in ipairs(patrolsNear(input)) do
    local mob = input.source:Mob(p.npcId)
    local level = mob and Threat.Level(mob, input.level)
    if
      hostile(mob, input.faction)
      and p.yards <= reach
      and level >= input.level - (mob.rank == "normal" and 1 or 3)
    then
      if not seen[p.npcId] then seen[p.npcId] = mob end
      local heavy = weight(mob, level)
      if not best or heavy > heaviest or (best == mob and p.yards < yards) then
        best, yards, heaviest = mob, p.yards, heavy
      end
    end
  end
  for _, mob in pairs(seen) do
    if mob ~= best then others[#others + 1] = mob end
  end
  table.sort(others, function(a, b) return a.id < b.id end)
  return best, yards, best and others or nil
end

function Threat.PullScore(pull, level)
  local mobs = { { level = pull.target.maxLevel, rank = pull.target.rank } }
  for _, a in ipairs(pull.adds) do
    mobs[#mobs + 1] = { level = Threat.Level(a.mob, pull.target.maxLevel), rank = a.mob.rank }
  end
  return Threat.Score(mobs, level)
end

function Threat.HoldUntil(input)
  local level = input.level
  for at = level, level + Threat.LOOK_AHEAD do
    local copy = {}
    for k, v in pairs(input) do
      copy[k] = v
    end
    copy.level = at
    local pull = Threat.Pull(copy)
    if not pull or Threat.PullScore(pull, at) <= Threat.SOLO_MAX then return at end
  end
  return nil
end

local function plural(name, n)
  if n == 1 or string.sub(name, -1) == "s" then return name end
  return name .. "s"
end

local function groupAdds(adds, targetLevel)
  local groups, order = {}, {}
  for _, a in ipairs(adds) do
    local g = groups[a.mob.name]
    if not g then
      g = { name = a.mob.name, n = 0, level = Threat.Level(a.mob, targetLevel) }
      groups[a.mob.name], order[#order + 1] = g, g
    end
    g.n = g.n + 1
  end
  return order
end

local function addsText(order, count)
  if #order == 0 then return "" end
  local parts = {}
  for i, g in ipairs(order) do
    parts[i] = string.format("%d %s (%d)", g.n, g.name, g.level)
  end
  local last = table.remove(parts)
  return " with "
    .. (#parts > 0 and (table.concat(parts, ", ") .. " and ") or "")
    .. last
    .. " close by: likely a "
    .. (count + 1)
    .. "-mob pull."
end

function Threat.Warning(pull, level, back)
  if not pull then return nil end
  local score = Threat.PullScore(pull, level)
  local held = back == nil or back > level
  local t = pull.target
  if not held and score < Threat.SOLO_MAX * Threat.WARN_SHARE and not tonumber(t.grouped) then return nil end
  local order = groupAdds(pull.adds, t.maxLevel)
  local text = string.format(
    "%s%s is level %d (%+d)",
    t.name,
    t.rank ~= "normal" and (" (" .. t.rank .. ")") or "",
    t.maxLevel,
    t.maxLevel - level
  ) .. addsText(order, #pull.adds)
  local first = order[1] and ("pull the " .. plural(order[1].name, order[1].n) .. " first") or nil
  if back == nil then return text .. (#order > 0 and " " or ". ") .. "Skip it or bring help." end
  if held then
    if first then return text .. " Come back at " .. back .. ", " .. first .. ", or bring help." end
    return text .. ". Come back at " .. back .. " or bring help."
  end
  if first then return text .. " P" .. string.sub(first, 2) .. "." end
  return text .. ": start it at full health."
end

local RANK_WORDS = { normal = "", rareelite = " rare elite" }

function Threat.Nearby(pull)
  local t = pull.target
  return string.format(
    "%s (level %s%s)%s nearby",
    t.name,
    t.maxLevel == Threat.UNKNOWN_LEVEL and "??" or tostring(t.maxLevel),
    RANK_WORDS[t.rank] or (" " .. t.rank),
    #pull.adds > 0 and (" and " .. #pull.adds .. " more") or ""
  )
end

function Threat.Around(input)
  local near = surroundings(input)
  local found, present = {}, {}
  for i, f in ipairs(near.spawns) do
    found[i] = f
    if f.mob and f.yards <= Threat.Aggro(Threat.Level(f.mob, input.level), input.level) then
      present[f.spawn.npcId] = true
    end
  end
  for _, p in ipairs(near.patrols) do
    if not present[p.spawn.npcId] then found[#found + 1] = p end
  end
  local groups, order, mobs = {}, {}, {}
  for _, f in ipairs(found) do
    local mob = f.mob
    local level = mob and Threat.Level(mob, input.level)
    if hostile(mob, input.faction) and f.yards <= Threat.Aggro(level, input.level) then
      mobs[#mobs + 1] = { level = level, rank = mob.rank }
      local g = groups[mob.id]
      if not g then
        g = { mob = mob, n = 0 }
        groups[mob.id], order[#order + 1] = g, g
      end
      g.n = g.n + 1
    end
  end
  if #mobs == 0 then return { text = "no hostile mob within reach", score = 0, count = 0 } end
  table.sort(order, function(a, b)
    local la, lb = Threat.Level(a.mob, input.level), Threat.Level(b.mob, input.level)
    if la ~= lb then return la > lb end
    return a.mob.name < b.mob.name
  end)
  local parts = {}
  for i, g in ipairs(order) do
    parts[i] = string.format(
      "%d %s (%s%d)",
      g.n,
      g.mob.name,
      g.mob.rank ~= "normal" and (g.mob.rank .. ", ") or "",
      Threat.Level(g.mob, input.level)
    )
  end
  return {
    text = #mobs .. (#mobs == 1 and " hostile mob" or " hostile mobs") .. " within reach: " .. table.concat(
      parts,
      ", "
    ),
    score = Threat.Score(mobs, input.level),
    count = #mobs,
  }
end

Threat.MAX_SPOTS = 20

local function pointsOf(o, i, ctx)
  return (ctx.spawns and ctx.spawns(ctx, o.npcs[i]))
    or (o.mobs and o.mobs[i] and o.mobs[i].points)
    or (#o.npcs == 1 and o.points)
    or {}
end

local function farmed(found)
  local most, yield = 0, 0
  for _, c in ipairs(found) do
    if c.score <= Threat.SOLO_MAX * Threat.LEVEL_FACTOR ^ (2 * Threat.LOOK_AHEAD) then
      most = math.max(most, c.yield)
    end
  end
  for _, c in ipairs(found) do
    yield = yield + c.yield
    if yield >= most * Threat.FARM_SHARE then return c end
  end
end

local function onArrow(p, a, ctx)
  if a.uiMapId ~= p.uiMapId then return false end
  local w, h = ctx.size(a.uiMapId)
  return w and h and mapYards(p, a, w, h) <= Threat.KILL_YARDS
end

local function nearArrow(points, arrows, ctx)
  local out = {}
  for _, p in ipairs(points) do
    for _, a in ipairs(arrows) do
      if onArrow(p, a, ctx) then
        out[#out + 1] = p
        break
      end
    end
  end
  return out
end

local function median(candidates)
  table.sort(candidates, function(a, b) return a.score < b.score end)
  local whole, passed = 0, 0
  for _, c in ipairs(candidates) do
    whole = whole + c.weight
  end
  for _, c in ipairs(candidates) do
    passed = passed + c.weight
    if passed >= whole / 2 then return c end
  end
end

local function inputAt(p, ctx)
  local w, h = ctx.size(p.uiMapId)
  if not (w and h) then return nil end
  return {
    spot = p,
    width = w,
    height = h,
    level = ctx.level,
    faction = ctx.faction,
    source = ctx.source,
    seen = ctx.seen,
  }
end

local function standingAt(p, ctx)
  local input = inputAt(p, ctx)
  if not input then return nil end
  input.still = true
  local pull = Threat.Standing(input)
  return { input = input, pull = pull, score = pull and Threat.PullScore(pull, ctx.level) or 0 }
end

local function judge(o, ctx, arrows)
  local found, met = {}, {}
  for i, npcId in ipairs(o.npcs or {}) do
    if ctx.pause then ctx.pause() end
    local points, candidates = pointsOf(o, i, ctx), {}
    if arrows then points = nearArrow(points, arrows, ctx) end
    for n, p in ipairs(points) do
      if n > Threat.MAX_SPOTS then break end
      if ctx.pause then ctx.pause() end
      local input = inputAt(p, ctx)
      if input then
        input.target, input.unique = npcId, o.need == 1 and #o.npcs == 1
        local pull = Threat.Pull(input)
        if pull then
          local c = { input = input, pull = pull, score = Threat.PullScore(pull, ctx.level), weight = 1 }
          candidates[#candidates + 1], met[#met + 1] = c, c
        end
      end
    end
    if #candidates > 0 then
      local typical = median(candidates)
      if arrows and o.rates then
        for _, c in ipairs(candidates) do
          c.weight = o.rates[i] or 0
        end
      end
      typical.yield = o.rates and (o.rates[i] or 0) * #points or 0
      found[#found + 1] = typical
    end
  end
  if arrows then return median(met) end
  table.sort(found, function(a, b) return a.score < b.score end)
  return farmed(found)
end

local function judgePlaces(o, ctx)
  local points, met = o.places, {}
  local stride = math.max(1, math.ceil(#points / Threat.MAX_SPOTS))
  for n = 1, #points, stride do
    if ctx.pause then ctx.pause() end
    met[#met + 1] = standingAt(points[n], ctx)
  end
  table.sort(met, function(a, b) return a.score < b.score end)
  local c = met[math.max(1, math.min(math.ceil((o.need or 1) / stride), math.ceil(#met / 2)))]
  return c and c.pull and c or nil
end

function Threat.Objective(o, ctx)
  if o.places then return judgePlaces(o, ctx) end
  return judge(o, ctx)
end

local function guardOf(o, ctx)
  local worst
  for _, a in ipairs(o.arrows) do
    local c = standingAt(a, ctx)
    local level = c and c.pull and c.pull.target.maxLevel
    if
      level
      and level > ctx.level + Threat.LOOK_AHEAD
      and level < Threat.UNKNOWN_LEVEL
      and (not worst or c.score > worst.score)
    then
      worst = c
    end
  end
  return worst
end

local function atArrow(o, ctx)
  if not (o.arrows and o.arrows[1]) then return nil end
  local here = judge(o, ctx, o.arrows)
  return here and guardOf(o, ctx) or here
end

local function worstAt(objectives, ctx, level, how)
  local at = {}
  for k, v in pairs(ctx) do
    at[k] = v
  end
  at.level = level
  local worst
  for _, o in ipairs(objectives) do
    local c = how(o, at)
    if c and (not worst or c.score > worst.score) then worst = c end
  end
  return worst
end

function Threat.Quest(objectives, ctx)
  local max = ctx.max or Threat.SOLO_MAX
  local function over(c) return c ~= nil and c.score > max end
  ctx.seen = ctx.seen or {}
  local plain = {}
  local typical = worstAt(objectives, ctx, ctx.level, function(o, at)
    plain[o] = Threat.Objective(o, at)
    return plain[o]
  end)
  local here = worstAt(objectives, ctx, ctx.level, function(o, at) return atArrow(o, at) or plain[o] end)
  local told = (over(typical) and not over(here)) and typical or here or typical
  if not told then return nil end
  local back
  local easy = ctx.easy or {}
  for level = ctx.level, ctx.level + Threat.LOOK_AHEAD do
    if easy[level] == nil then
      local now = level == ctx.level
      easy[level] = not over(now and typical or worstAt(objectives, ctx, level, Threat.Objective))
        and not over(now and here or worstAt(objectives, ctx, level, atArrow))
    end
    if easy[level] then
      back = level
      break
    end
  end
  return {
    back = back,
    held = back == nil or back > ctx.level,
    pull = told.pull,
    score = told.score,
    spot = told.input.spot,
    text = Threat.Warning(told.pull, ctx.level, back),
  }
end

ns.Threat = Threat
ns.Boot:Step("Features\\Survival\\Threat.lua")
