-- The route replay (tests/route-replay.test.mjs): every compiled route step of one faction through the step frame, the
-- arrow and the route's own stops, in the real addon code with the game faked. Set before it runs: __route (the
-- faction's GeneratedRoute), __faction, __zones ({ [uiMapId] = name }), __quests and __npcs (QuestieDB quests and NPCs
-- derived from data/quests, or nil). Leaves __replay = { checks = { [name] = { count, examples } }, stats }.
local ns = __addon_ns
local api = ns.ClientApi
local Port, Guide, Filter = ns.RoutePort, ns.RouteGuide, ns.RouteFilter
local route = ns.Facade.Route

-- Frames that remember their text and whether they show (as tests/lua/route-guide.spec.lua's).
local function fake(kind)
  local object = { kind = kind, shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function() return fake("Frame") end
api.Global = function(name) return name == "TauracleData" and TauracleData or fake("UIParent") end
api.InCombat = function() return false end
api.PlayerFaction = function() return __faction end
api.PlayerClass = function() return current_class end
api.Now = function() return 1 end
api.Money = function() return nil end
api.SkillRank = function() return nil end
api.KnownSpell = function() return false end
api.After = function(_, fn) fn() end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
-- The journal would keep every step of every walk.
ns.Journal.Append = function() end

local checks, stats = {}, { runs = {}, plans = {}, unfit = {}, walked = 0, rendered = 0, reached = 0, contexts = 0, ms = {} }
local MAX_EXAMPLES = 10
local function fail(name, example)
  local c = checks[name] or { count = 0, examples = {} }
  checks[name] = c
  c.count = c.count + 1
  if #c.examples < MAX_EXAMPLES then c.examples[#c.examples + 1] = example end
end
local function pass(name) checks[name] = checks[name] or { count = 0, examples = {} } end
-- How often a check that waits on something (a crossing, a stop, a ghost) got to run: stats.runs.
local function ran(name) stats.runs[name] = (stats.runs[name] or 0) + 1 end

-- ---- The world: each map's yards from the guide's own world points (`.goto map/instance x,y --c:zone,zx,zy`), as
-- HereBeDragons places them: world x = left - zx * width, world y = top - zy * height. A map with fewer than two such
-- points gets a world of its own (instance 100000 + uiMapId), so nothing on it joins a real continent.
local fit = {}
do
  local sums = {}
  for _, guide in ipairs(__fitGuides) do
    for _, step in ipairs(guide.steps) do
      local all = { step.point }
      for _, p in ipairs(step.points or {}) do all[#all + 1] = p end
      for _, p in ipairs(all) do
        if p and p.space == "world" and p.zx and p.zy and p.x and p.y and p.uiMapId then
          local s = sums[p.uiMapId] or { n = 0, inst = p.instance, xs = {}, ys = {} }
          sums[p.uiMapId] = s
          s.n = s.n + 1
          s.xs[#s.xs + 1], s.ys[#s.ys + 1] = { p.zx, p.x }, { p.zy, p.y }
        end
      end
    end
  end
  local function line(points)
    local n, sx, sy, sxx, sxy = #points, 0, 0, 0, 0
    for _, q in ipairs(points) do sx, sy, sxx, sxy = sx + q[1], sy + q[2], sxx + q[1] * q[1], sxy + q[1] * q[2] end
    local d = n * sxx - sx * sx
    if math.abs(d) < 1e-9 then return nil end
    local slope = (n * sxy - sx * sy) / d
    return (sy - slope * sx) / n, slope
  end
  for uiMapId, s in pairs(sums) do
    local x0, xs = line(s.xs)
    local y0, ys = line(s.ys)
    if x0 and y0 and xs < 0 and ys < 0 then fit[uiMapId] = { x0 = x0, xs = xs, y0 = y0, ys = ys, inst = s.inst } end
  end
end
local function transform(uiMapId)
  local f = fit[uiMapId]
  if f then return f end
  local m = __clientMaps and __clientMaps[uiMapId]
  if m then
    fit[uiMapId] = { x0 = m[3], xs = -m[1], y0 = m[4], ys = -m[2], inst = m[5] }
    return fit[uiMapId]
  end
  stats.unfit[uiMapId] = true
  return { x0 = 0, xs = -1000, y0 = 0, ys = -1000, inst = 100000 + uiMapId, own = true }
end
api.MapToWorld = function(uiMapId, x, y)
  if not (uiMapId and x and y) then return nil end
  local f = transform(uiMapId)
  return f.x0 + f.xs * x, f.y0 + f.ys * y, f.inst
end
api.MapPosFromWorld = function(_, x, y, uiMapId)
  local f = transform(uiMapId)
  return (x - f.x0) / f.xs, (y - f.y0) / f.ys
end
api.WorldToMap = function(instance, x, y, uiMapId)
  local f = uiMapId and transform(uiMapId)
  if not (f and instance == f.inst) then return nil end
  local mx, my = (x - f.x0) / f.xs, (y - f.y0) / f.ys
  if mx < 0 or mx > 1 or my < 0 or my > 1 then return nil end
  return mx, my
end

-- ---- The player.
local player = { x = 0, y = 0, inst = -1, map = nil }
local function yardsTo(inst, x, y)
  if inst ~= player.inst then return nil end
  return math.sqrt((x - player.x) ^ 2 + (y - player.y) ^ 2)
end
local function standAt(uiMapId, x, y)
  local wx, wy, inst = api.MapToWorld(uiMapId, x, y)
  if wx then player.x, player.y, player.inst, player.map = wx, wy, inst, uiMapId end
end
local function standAtWorld(w, uiMapId)
  player.x, player.y, player.inst = w.x, w.y, w.inst
  if uiMapId then player.map = uiMapId end
end
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return player.map end
api.PlayerMapPosition = function()
  if not player.map then return nil end
  return player.map, api.MapPosFromWorld(player.inst, player.x, player.y, player.map)
end
api.MapZone = function(uiMapId) return uiMapId end
api.MapName = function(uiMapId) return uiMapId and __zones[uiMapId] or nil end
api.MapContinent = function(uiMapId) return uiMapId and transform(uiMapId).inst end
api.SubZoneText = function() return "" end
api.AreaName = function() return nil end
api.WorldVector = function(uiMapId, x, y)
  local wx, wy, inst = api.MapToWorld(uiMapId, x, y)
  local yards = wx and yardsTo(inst, wx, wy)
  if not yards then return nil end
  return 0, yards
end
api.WorldVectorAt = function(inst, x, y)
  local yards = yardsTo(inst, x, y)
  if not yards then return nil end
  return 0, yards
end

-- ---- The quest log: what the walk has done. The api answers from it, so the route's own state (Service.lua) reads it.
local log = { done = {}, inLog = {}, complete = {}, level = 1 }
api.IsQuestCompleted = function(q) return log.done[q] == true end
api.IsQuestInLog = function(q) return log.inLog[q] == true end
api.IsQuestComplete = function(q) return log.complete[q] == true end
api.QuestObjectiveDone = function(q) return log.complete[q] == true end
api.QuestObjectives = function(q)
  local info = __quests and __quests[q]
  local out = {}
  for i = 1, math.max(1, #(info and info.objectives or {})) do out[i] = { fulfilled = 0, required = 1, finished = log.complete[q] == true } end
  return out
end
-- The game's objective text is not in the data: the count alone.
api.QuestObjectiveProgress = function(q) return nil, log.complete[q] and 1 or 0, 1 end
api.QuestLogIds = function()
  local out = {}
  for q in pairs(log.inLog) do out[#out + 1] = q end
  table.sort(out)
  return out
end
api.PlayerLevel = function() return log.level end
api.PlayerXP = function() return 0, 1000 end
api.HostileTarget = function() return false end
api.UnitInSight = function() return nil end
api.HearthReady = function() return false end
api.BindLocation = function() return nil end
api.BoundAt = function() return nil end
api.PlayerGhost = function() return false end
api.CorpsePoint = function() return nil end
api.OnTaxi = function() return false end
api.MacroSlot = function() return nil end
-- The route's own state as Port reads it, over the same log.
local st = {
  Done = function(_, q) return log.done[q] == true end,
  InLog = function(_, q) return log.inLog[q] == true end,
  Complete = function(_, q) return log.complete[q] == true end,
  Objective = function(_, q) return log.complete[q] == true end,
  Level = function() return log.level end,
  Xp = function() return 0, 1000 end,
  KnowsFlight = function(_, location) return ns.Flights:Knows(location) end,
  -- As Service.lua's: every group quest and one single quest turned in, no exclusive quest taken.
  Waits = function(self, q)
    local p = __quests and __quests[q]
    if not p then return nil end
    for _, id in ipairs(p.exclusiveTo or {}) do if self:Done(id) or self:InLog(id) then return { took = id } end end
    for _, id in ipairs(p.preQuestGroup or {}) do if not self:Done(id) then return { needs = id } end end
    local single = p.preQuestSingle or {}
    if #single == 0 then return nil end
    local needs = single[1]
    for _, id in ipairs(single) do
      if self:Done(id) then return nil end
      if self:InLog(id) then needs = id end
    end
    return { needs = needs }
  end,
}
ns.Facade.Quests = {
  Finished = function()
    local out = {}
    for q in pairs(log.inLog) do if log.complete[q] then out[#out + 1] = q end end
    table.sort(out)
    return out
  end,
  Xp = function() return 0 end,
}

-- ---- Sources: the chain the walk is on, QuestieDB (derived, when given), Next Step's travel data, RestedXP's
-- flight times.
local slice = {}
-- Under RestedXP's id: the plan's default source order for StepsFor names it (Kernel/Plan.lua).
local REPLAY = { id = "RestedXP", trust = "verified", probe = function() return true, "ok" end,
  provides = { RouteSource = { StepsFor = function() return #slice > 0 and slice or nil end } } }
local LETTER = { Horde = "H", Alliance = "A" }
-- Flight masters: the NPC each `.fp` step targets, where the step stands.
local flightMasters = {}
do
  local seen = {}
  for _, guide in ipairs(__route.guides) do
    for _, step in ipairs(guide.steps) do
      local fp, name
      for _, e in ipairs(step.elements) do
        if e.kind == "fp" then fp = e end
        if e.kind == "target" then name = name or e.name end
      end
      local point = fp and name and Port.MapPoint(step.point, api.MapPosFromWorld)
      if point and not seen[name] then
        seen[name] = true
        flightMasters[#flightMasters + 1] = { id = 900000 + #flightMasters, name = name, friendly = LETTER[__faction], points = { point } }
      end
    end
  end
end
local QUESTIE = { id = "ReplayQuestie", trust = "verified", probe = function() return true, "ok" end, provides = { QuestSource = {
  Quest = function(_, id) return __quests and __quests[id] end,
  Npc = function(_, id) return __npcs and __npcs[id] end,
  Prerequisites = function(_, id)
    local q = __quests and __quests[id]
    if not q then return nil end
    return { name = q.name, single = q.preQuestSingle or {}, group = q.preQuestGroup or {}, exclusive = q.exclusiveTo or {} }
  end,
  NpcFlags = function() return { FLIGHT_MASTER = 8192 } end,
  NpcsWithFlags = function(_, flags) return flags.FLIGHT_MASTER and { FLIGHT_MASTER = flightMasters } or {} end,
} } }
local registry = ns.SourceRegistry.New()
registry:Register(REPLAY)
registry:Register(QUESTIE)
registry:Register(ns.SourceAdapters.NextStep)
registry:Register(ns.SourceAdapters.RestedXPTravel)
registry:Load()
ns.Sources = registry
ns.Flights.ready = true

-- The player's choices: steps set aside after a stall.
local skipped = {}
ns.RouteChoices = { Skipped = function() return skipped end, Excluded = function() return nil end, Note = function() return nil end,
  Forget = function() end }

-- ---- Text checks.
local function plain(text) return (string.gsub(string.gsub(text or "", "|c%x%x%x%x%x%x%x%x", ""), "|r", "")) end
local function lines(text)
  local out = {}
  for l in string.gmatch(plain(text), "[^\n]+") do out[#out + 1] = l end
  return out
end
-- A name the line says twice where two parts are joined ("Turn in Ziz Fizziks to Ziz Fizziks", "Kaya · Kaya"): a part
-- of two or more words that is, or ends, the part before it.
local JOINERS = { " \194\183 ", " %- ", ", ", "; ", " to ", " in ", " at ", " from ", ": " }
local function repeated(line)
  local parts, rest = {}, string.lower(line)
  while true do
    local cut, len
    for _, j in ipairs(JOINERS) do
      local s, e = string.find(rest, j)
      if s and (not cut or s < cut) then cut, len = s, e - s + 1 end
    end
    if not cut then parts[#parts + 1] = rest break end
    parts[#parts + 1] = string.sub(rest, 1, cut - 1)
    rest = string.sub(rest, cut + len)
  end
  for i = 2, #parts do
    local a, b = parts[i - 1], (string.gsub(parts[i], "%s*%d+/%d+$", ""))
    if string.find(b, "%S+%s+%S") and (a == b or string.sub(a, -#b - 1) == " " .. b) then return b end
  end
  return nil
end
local function checkText(where, id, text)
  local seen = {}
  for _, l in ipairs(lines(text)) do
    if seen[l] then fail(where .. ": a line said twice", id .. ": " .. l) end
    seen[l] = true
    local r = repeated(l)
    if r then fail(where .. ": words said twice in a line", id .. ": " .. l) end
    if string.find(l, "::%d") then fail(where .. ": shows a guide's NPC id", id .. ": " .. l) end
  end
end

-- A headline says what to do: never empty, and never the "Next route step" stand-in, unless the step's only words are a
-- quest the derived QuestieDB data lacks (in the game QuestieDB names it); those are counted in stats.unnamed.
local function checkHeadline(id, step, head)
  local stand = string.find(head, "Next route step", 1, true)
  if head ~= "" and not stand then return end
  if stand and not step.text then
    for _, e in ipairs(step.elements) do
      if e.questId and not (__quests and __quests[e.questId]) then
        stats.unnamed = (stats.unnamed or 0) + 1
        return
      end
    end
  end
  fail("step frame: no headline", id .. ": " .. head)
end

local function describe(step, ctx)
  local look = {
    status = function(e) return Port.Element(e, ctx, st) end,
    xp = function() return nil end,
    name = function(q) return __quests and __quests[q] and __quests[q].name end,
    waits = function(q) return st.Waits and st:Waits(q) end,
    inLog = function(q) return st:InLog(q) end,
    objectives = function(q) return #api.QuestObjectives(q) end,
    progress = function(q, i) return api.QuestObjectiveProgress(q, i) end,
  }
  local view = route:View(step, ctx, st)
  return ns.RouteLine.Describe(step, view, look), view
end

-- ---- Arrow checks: the plan Route:Guide made for a step, from where the player stands.
local LEGS = { crossing = true, dock = true, flight = true, cave = true, corpse = true, healer = true }
local function worldOf(arrow)
  if arrow.instance then return { x = arrow.x, y = arrow.y, inst = arrow.instance } end
  local x, y, inst = api.MapToWorld(arrow.uiMapId, arrow.x, arrow.y)
  return x and { x = x, y = y, inst = inst } or nil
end
local function label() return ns.Arrow.frame and ns.Arrow.frame.text.text or nil end

local function checkArrow(id, step, plan)
  local point = route:Point(step)
  if point and not plan then fail("arrow: a step with a place has no plan", id) end
  if not plan then return end
  stats.plans[plan.kind] = (stats.plans[plan.kind] or 0) + 1
  local target = ns.Arrow.target
  if not target then
    fail("arrow: a plan but no arrow target", id .. " (" .. plan.kind .. ")")
    return
  end
  local text = label() or ""
  if LEGS[plan.kind] then
    if not (target.leg and target.leg.kind == plan.kind) then fail("arrow: a travel leg's target does not name the leg", id .. " (" .. plan.kind .. ")") end
    if string.find(text, "here", 1, true) then fail("arrow: 'here' on a travel leg", id .. ": " .. text) end
    if plan.kind == "crossing" and not plan.into then fail("arrow: a crossing that names no zone", id) end
  end
  -- Standing on the arrow's target: only the step itself is "here" with the check mark.
  local back = { x = player.x, y = player.y, inst = player.inst, map = player.map }
  local w = worldOf(plan.arrow)
  if w then
    standAtWorld(w)
    ns.Arrow:Draw()
    local at = label() or ""
    if LEGS[plan.kind] then
      if ns.Arrow.frame.arrived then fail("arrow: check mark on a travel leg", id .. " (" .. plan.kind .. ")") end
      if string.find(at, "here", 1, true) then fail("arrow: 'here' on a travel leg", id .. " (" .. plan.kind .. "): " .. at) end
    elseif not (target.area or target.trail or target.sight) then
      if not ns.Arrow.frame.arrived then fail("arrow: no check mark at the step", id) end
      if not string.find(at, "here", 1, true) then fail("arrow: not 'here' at the step", id .. ": " .. at) end
    end
    -- At a crossing (within Guide.CROSSED yards, before the zone changes) the arrow moves on to the next leg.
    if plan.kind == "crossing" then
      ran("crossing")
      standAtWorld({ x = w.x + 5, y = w.y, inst = w.inst })
      local ok, again = pcall(route.Guide, route, step)
      if ok and again and again.key == plan.key then fail("arrow: still on a crossing the player stands at", id) end
    end
  end
  player.x, player.y, player.inst, player.map = back.x, back.y, back.inst, back.map
end

-- ---- The walk: a character's chained guides, each step done in turn.
local RACES = { Alliance = { "Human", "Dwarf", "Gnome", "NightElf", "Skyborne" }, Horde = { "Orc", "Troll", "Tauren", "Scourge", "Skyborne" } }
local CLASSES = { "WARRIOR", "HUNTER", "ROGUE", "PRIEST", "MAGE", "WARLOCK", "DRUID", "SHAMAN", "PALADIN" }
local contexts = {}
for _, variant in ipairs({ "standard", "survival" }) do
  local races = RACES[__faction]
  for i = 1, math.max(#races, #CLASSES) do
    contexts[#contexts + 1] = { class = CLASSES[(i - 1) % #CLASSES + 1], race = races[(i - 1) % #races + 1], faction = __faction,
      game = "FOREVER", gender = "MALE", locale = "enUS", variant = variant, safe = variant == "survival" }
  end
end

local reached = {}
local current_ctx
route.Context = function()
  local c = {}
  for k, v in pairs(current_ctx) do c[k] = v end
  c.level, c.uiMapId, c.mode, c.skipped = log.level, player.map, "fast", skipped
  return c
end

local function chainOf(ctx)
  local c = {}
  for k, v in pairs(ctx) do c[k] = v end
  c.level = 1
  return Port.Chain(__route.guides, c)
end

-- Port.Upcoming over the whole chain, once per game state: a refresh asks it several times (the step, its hints, the
-- line's preview) with nothing changed between. The key holds everything it reads: the state, the character, the
-- level, and the log, flight paths and skips, which only grow within a walk except the log's open quests (listed).
-- The walk only: the render phase rewrites the log freely.
local upcoming, memo, memoKey, walkNo = Port.Upcoming, {}, nil, 0
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function sorted(t) local out = {} for q in pairs(t) do out[#out + 1] = q end table.sort(out) return table.concat(out, ",") end
local function stateKey(ctx)
  local flights = TauracleCharacter.flights and TauracleCharacter.flights.known or {}
  return table.concat({ walkNo, ctx.class, ctx.race, ctx.variant, tostring(ctx.level), log.level, count(log.done), sorted(log.inLog),
    sorted(log.complete), count(flights), count(skipped), count(ctx.skipped or {}), count(ctx.excluded or {}) }, "|")
end
local function copy(items, n)
  local out = {}
  for i = 1, math.min(math.max(n, 1), #items) do -- as Upcoming: one item even for n < 1
    local item = items[i]
    out[i] = { step = item.step, position = item.position, passed = item.passed, start = item.start }
  end
  return out
end
local function memoized(steps, ctx, state, n)
  local key = tostring(state) .. "|" .. stateKey(ctx)
  if key ~= memoKey then memo, memoKey = setmetatable({}, { __mode = "k" }), key end
  -- Upcoming(n) is the first n of Upcoming with no limit (the first's `passed` is the same either way).
  local all = memo[steps] or upcoming(steps, ctx, state, math.huge)
  memo[steps] = all
  return copy(all, n)
end

-- Marks the open quest, xp and flight path elements of a step done; returns how many.
local function finish(step, ctx)
  local n = 0
  for _, e in ipairs(step.elements) do
    local status = Port.Element(e, ctx, st)
    if status == "unfinished" and e.kind == "turnin" and not e.skipIfIncomplete then log.complete[e.questId], status = true, "open" end
    if status == "open" then
      n = n + 1
      if e.kind == "accept" then log.inLog[e.questId] = true
      elseif e.kind == "complete" then log.complete[e.questId] = true
      elseif e.kind == "turnin" then log.done[e.questId], log.inLog[e.questId], log.complete[e.questId] = true, nil, nil
      elseif e.kind == "xp" then log.level = math.max(log.level, e.level + (((e.xp or 0) > 0) and 1 or 0))
      elseif e.kind == "fp" then
        -- Talking to the flight master opens his map: every name he may be is read (Flights:Read).
        local known = ns.Plan:Character().flights.known
        known[e.location] = true
        for _, m in ipairs(ns.Flights:Masters()) do
          for _, name in ipairs(m.names) do
            if ns.Flights.Matches(name, e.location) or m.zone == e.location then
              for _, n in ipairs(m.names) do known[n] = true end
            end
          end
        end
      end
    end
  end
  return n
end

local function protect(where, id, fn, ...)
  local ok, a, b = pcall(fn, ...)
  if not ok then
    local message = string.gsub(tostring(a), "^[^:]*:%d+: ", "")
    fail("no Lua error: " .. where .. ": " .. message, id)
    return false
  end
  return true, a, b
end

local function walk(ctx)
  current_ctx = ctx
  current_class = ctx.class
  log.done, log.inLog, log.complete, log.level = {}, {}, {}, 1
  for k in pairs(skipped) do skipped[k] = nil end
  TauracleCharacter.flights = { seen = true, known = {} }
  -- Each walk is a new character: no saved route mark (D43).
  TauracleCharacter.route = nil
  local chain = chainOf(ctx)
  if #chain == 0 then return end
  stats.contexts = stats.contexts + 1
  local first = chain[1].point and Port.MapPoint(chain[1].point, api.MapPosFromWorld)
  if first then standAt(first.uiMapId, first.x, first.y) end
  -- The whole chain, as the game hands the route (RouteSource StepsFor): one table per walk, never refilled, since the
  -- route keeps what it learns of a step list by the table (the quests it names further on, its labels).
  slice = {}
  for i, step in ipairs(chain) do slice[i] = step end
  local from, lastId, guard, repeats = 1, nil, 0, 0
  while from <= #chain and guard < #chain * 3 do
    guard = guard + 1
    log.level = math.max(log.level, chain[from].first or 1)
    route.lastId = false
    local ok = protect("Refresh", chain[from].id, route.Refresh, route)
    local current = ok and route.current
    if not current then
      -- The route says it has ended: no step it skips past may still hold something open to do.
      local ctx3, mark, left = route:Context(), 0, nil
      for i, s in ipairs(chain) do
        if Port.Applies(s, ctx3, st) then
          for _, e in ipairs(s.elements) do if Port.Element(e, ctx3, st) == "done" then mark = i end end
        end
      end
      for i = from, #chain do
        local s = chain[i]
        if not left and not s.optional and not s.completewith and not Port.Skipped(s, ctx3) and Port.Applies(s, ctx3, st) then
          for _, e in ipairs(s.elements) do if Port.Element(e, ctx3, st) == "open" then left = { i, s, e } end end
        end
      end
      if left then
        fail("progress: the route ends with a step left to do", string.format("%s %s %s: %s (%s %s) at %d of %d, last done at %s",
          ctx.variant, ctx.race, ctx.class, left[2].id, left[3].kind, tostring(left[3].questId or left[3].level or left[3].location), left[1],
          #chain, tostring(chain[mark] and chain[mark].id)))
      end
      break
    end
    local step, id = current.value, current.value.id
    stats.walked = stats.walked + 1
    if not reached[id] then reached[id] = true; stats.reached = stats.reached + 1 end
    local frame = ns.RouteLine.frame and ns.RouteLine.frame.text.text or ""
    local head = lines(frame)[1] or ""
    checkHeadline(id, step, head)
    checkText("step frame", id, frame)
    ns.RouteLine:Expand(true)
    checkText("hover panel", id, ns.RouteLine.detail and ns.RouteLine.detail.text.text)
    ns.RouteLine:Expand(false)
    checkArrow(id, step, route.plan)
    if current.inserted then
      if string.sub(id, 1, 12) == "tauracle:fp:" then
        ran("flight path stop")
        local e = step.elements[1]
        if ns.Flights:Knows(e.location) then fail("flight path stop: for a path the character knows", id) end
        local w = worldOf({ uiMapId = step.point.uiMapId, x = step.point.zx, y = step.point.zy })
        local next = current.guided and route:Point(current.guided)
        local detour = w and Guide.Detour({ x = player.x, y = player.y, inst = player.inst }, w, next and worldOf(next)) or math.huge
        local goal = next and worldOf(next)
        local function far(p) return math.sqrt((p.x - player.x) ^ 2 + (p.y - player.y) ^ 2) end
        if detour > Port.TURNIN_DETOUR and not (w and w.inst == player.inst and (goal and goal.inst ~= player.inst or goal and far(w) <= far(goal) * 1.1)) then
          fail("flight path stop: farther than the goal", id .. string.format(" (%.0f yd out of the way)", detour))
        end
      end
      stats.inserted = (stats.inserted or 0) + 1
    end
    -- Dead on every tenth step, 300 yd from the corpse: the arrow leads back to it, never "here".
    if stats.walked % 10 == 0 then
      ran("ghost")
      local mx, my = select(2, api.PlayerMapPosition())
      local corpse = player.map and { uiMapId = player.map, x = mx, y = my }
      api.PlayerGhost, api.CorpsePoint = function() return true end, function() return corpse end
      standAtWorld({ x = player.x + 300, y = player.y, inst = player.inst })
      route.lastId = false
      if protect("Refresh (ghost)", id, route.Refresh, route) and corpse then
        -- A step that asks to die and come back (deathskip) points at the spirit healer instead.
        if not (route.plan and (route.plan.kind == "corpse" or route.plan.kind == "healer")) then fail("arrow: a ghost's arrow is not on the corpse", id) end
        checkArrow(id, step, route.plan)
      end
      api.PlayerGhost, api.CorpsePoint = function() return false end, function() return nil end
      standAtWorld({ x = player.x - 300, y = player.y, inst = player.inst })
    end
    local ctx2 = route:Context()
    local did = finish(step, ctx2)
    if current.inserted and string.sub(id, 1, 12) == "tauracle:fp:" then
      -- At the flight master the stop sent the player to: his map opens and is read (Flights:Read).
      local known = ns.Plan:Character().flights.known
      for _, m in ipairs(ns.Flights:Masters()) do
        if "tauracle:fp:" .. m.id == id then for _, n in ipairs(m.names) do known[n] = true end end
      end
      did = did + 1
    end
    repeats = (id == lastId) and repeats + 1 or 0
    if did == 0 or repeats > 3 then
      -- The route shows this step, yet nothing on it is open to do: it would hold the route for good.
      local open = {}
      for _, e in ipairs(step.elements) do open[#open + 1] = e.kind .. "=" .. tostring(Port.Element(e, ctx2, st)) end
      fail("progress: a step the player cannot finish holds the route", id .. " [" .. table.concat(open, ",") .. "]")
      skipped[Port.Key(step)] = true
      skipped[id] = true
    end
    lastId = id
    local target = route:Point(step)
    if target then standAt(target.uiMapId, target.x, target.y) end
    if not current.inserted then from = current.position end
  end
  stats.ends = stats.ends or {}
  stats.ends[#stats.ends + 1] = string.format("%s %s %s: %d of %d (%s, level %d)", ctx.variant, ctx.race, ctx.class, from, #chain,
    tostring(chain[from] and chain[from].id), log.level)
  local masters, settled, known, landings = ns.Flights:Masters(), 0, 0, 0
  for _, m in ipairs(masters) do
    if #m.names == 1 then settled = settled + 1 end
  end
  for _ in pairs(TauracleCharacter.flights.known) do known = known + 1 end
  stats.flights = string.format("masters=%d settled=%d known=%d landings=%d", #masters, settled, known, #ns.Flights:Landings(player.inst))
end

-- ---- Every step on its own: the frame text with its quest elements open, and the arrow from the step before it.
local function render(ctx, guide)
  current_ctx = ctx
  current_class = ctx.class
  for i, step in ipairs(guide.steps) do
    log.done, log.inLog, log.complete, log.level = {}, {}, {}, math.max(1, tonumber(string.match(guide.name or "", "^(%d+)")) or 1)
    for _, e in ipairs(step.elements) do
      if e.kind == "turnin" then log.inLog[e.questId], log.complete[e.questId] = true, true end
      if e.kind == "complete" then log.inLog[e.questId] = true end
    end
    for _, e in ipairs(step.elements) do if e.kind == "accept" then log.inLog[e.questId], log.complete[e.questId] = nil, nil end end
    local id = (guide.name or "?") .. "#" .. i
    step.id = step.id or id
    local prev = guide.steps[i - 1]
    local from = prev and prev.point and Port.MapPoint(prev.point, api.MapPosFromWorld)
    if from then standAt(from.uiMapId, from.x, from.y) end
    stats.rendered = stats.rendered + 1
    local c = route:Context()
    local ok, model = protect("Describe", id, describe, step, c)
    if ok then
      local compact = ns.RouteLine.Compact(model)
      local head = lines(compact)[1] or ""
      -- Only a step with something open to do is ever the step shown.
      local open = false
      for _, e in ipairs(step.elements) do open = open or Port.Element(e, c, st) == "open" end
      if open then
        checkHeadline(id, step, head)
        checkText("step frame", id, compact)
        local hover = lines(ns.RouteLine.Detail(model, {}))
        checkText("hover panel", id, table.concat(hover, "\n"))
        for j = 2, #hover do
          if string.find(hover[1], hover[j], 1, true) then fail("hover panel: a line its first line already says", id .. ": " .. hover[j]) end
        end
      end
    end
    local ok2, plan = protect("Guide", id, route.Guide, route, step)
    if ok2 then
      slice[1] = nil
      local ok3 = protect("Draw", id, route.Draw, route, { value = step }, plan)
      if ok3 then checkArrow(id, step, plan) end
    end
  end
end

-- ---- Turn-in stops for every quest the route turns in: the text names the quest, then its finisher and zone once.
local function turnins()
  for _, guide in ipairs(__route.guides) do
    for _, step in ipairs(guide.steps) do
      for _, e in ipairs(step.elements) do
        local info = e.kind == "turnin" and __quests and __quests[e.questId]
        if info then
          local by = nil
          for _, npcId in ipairs(info.finishers or {}) do by = by or (__npcs[npcId] and __npcs[npcId].name) end
          local made = Port.Priority({ turnIns = true, player = { x = 0, y = 0, inst = 1 }, detour = function() return 0 end,
            turnins = { { questId = e.questId, questName = info.name, by = by, zone = "Zone", world = { x = 0, y = 0, inst = 1 } } } })
          local text = made and made.reason or ""
          ran("turn-in stop")
          local r = repeated(text)
          if r then fail("turn-in stop: words said twice", e.questId .. ": " .. text) end
          if by and not string.find(text, by, 1, true) then fail("turn-in stop: does not name the finisher", e.questId .. ": " .. text) end
          if not string.find(text, info.name, 1, true) then fail("turn-in stop: does not name the quest", e.questId .. ": " .. text) end
          if not string.find(text, " in Zone", 1, true) then fail("turn-in stop: does not name the zone", e.questId .. ": " .. text) end
        end
      end
    end
  end
end

-- ---- Filters: every word one Filter.lua can match, or one RestedXP uses to switch a line off.
local KNOWN = { Alliance = true, Horde = true, Human = true, Dwarf = true, Gnome = true, NightElf = true, Skyborne = true, Orc = true,
  Troll = true, Tauren = true, Undead = true, Scourge = true }
for _, c in ipairs(CLASSES) do KNOWN[string.sub(c, 1, 1) .. string.lower(string.sub(c, 2))] = true end
-- Words that never match on Forever: RestedXP's off switches and other games' races and seasons.
local OFF = { skip = true, none = true, None = true, tbc = true, wotlk = true, sod = true, era = true, Sod = true, BloodElf = true,
  Draenei = true, Blood = true, Elf = true }
local function checkFilter(where, filter)
  if not filter then return end
  if string.find(filter, "--", 1, true) then fail("filter: holds a comment", where .. ": " .. filter) end
  for word in string.gmatch(filter, "[%w_]+") do
    if not (KNOWN[word] or OFF[word] or tonumber(word) or word == "Male" or word == "Female") then
      fail("filter: a word no character matches", where .. ": " .. word .. " in '" .. filter .. "'")
    end
  end
end
local function filters()
  for _, guide in ipairs(__route.guides) do
    checkFilter(guide.name .. " (guide)", guide.filter)
    checkFilter(guide.name .. " (defaultfor)", guide.defaultfor)
    for i, step in ipairs(guide.steps) do
      local id = guide.name .. "#" .. i
      checkFilter(id, step.filter)
      for _, e in ipairs(step.elements) do checkFilter(id .. " " .. e.kind, e.filter) end
      for _, g in ipairs(step.guards) do checkFilter(id .. " " .. g.kind, g.filter) end
      for _, o in ipairs(step.optionalIf or {}) do checkFilter(id .. " optional", o.filter) end
    end
  end
end

local clock = os.clock
local t = clock()
for _, check in ipairs({ "step frame: no headline", "step frame: a line said twice", "step frame: words said twice in a line",
  "hover panel: a line said twice", "hover panel: words said twice in a line", "step frame: shows a guide's NPC id",
  "hover panel: shows a guide's NPC id", "arrow: a step with a place has no plan",
  "arrow: a plan but no arrow target", "arrow: a travel leg's target does not name the leg", "arrow: 'here' on a travel leg",
  "arrow: check mark on a travel leg", "arrow: no check mark at the step", "arrow: not 'here' at the step",
  "arrow: still on a crossing the player stands at", "arrow: a crossing that names no zone", "arrow: a ghost's arrow is not on the corpse",
  "progress: a step the player cannot finish holds the route", "progress: the route ends with a step left to do", "flight path stop: for a path the character knows",
  "flight path stop: farther than the goal", "turn-in stop: words said twice", "turn-in stop: does not name the finisher",
  "turn-in stop: does not name the quest", "turn-in stop: does not name the zone", "filter: holds a comment", "filter: a word no character matches" }) do pass(check) end
filters()
turnins()
stats.ms.static = math.floor((clock() - t) * 1000)
t = clock()
Port.Upcoming = memoized
for _, ctx in ipairs(contexts) do walkNo = walkNo + 1; walk(ctx) end
Port.Upcoming = upcoming
slice = {}
stats.ms.walk = math.floor((clock() - t) * 1000)
t = clock()
for _, guide in ipairs(__route.guides) do
  local ctx
  for _, c in ipairs(contexts) do
    if c.variant == guide.variant and Filter.Applies(guide.filter, c) then ctx = ctx or c end
  end
  render(ctx or contexts[1], guide)
end
stats.ms.render = math.floor((clock() - t) * 1000)
local unfit = {}
for id in pairs(stats.unfit) do unfit[#unfit + 1] = id end
table.sort(unfit)
stats.unfit = unfit
stats.steps = 0
for _, guide in ipairs(__route.guides) do stats.steps = stats.steps + #guide.steps end
__replay = { checks = checks, stats = stats }
