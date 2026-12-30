local ns = __addon_ns
local api = ns.ClientApi
local Port = ns.RoutePort
local route = ns.Facade.Route

local function fake()
  local object = { shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake() end
  object.CreateTexture = function() return fake() end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake() end
api.Global = function(name)
  if name == "TauracleData" then return TauracleData end
  return fake()
end
api.InCombat = function() return false end
api.InInstance = function() return false end
api.PlayerFaction = function() return "Horde" end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerRaceId = function() return 6 end
api.PlayerClassId = function() return 11 end
local NOW = 1000
api.Now = function() return NOW end
api.Money = function() return nil end
api.KnownSpell = function() return false end
api.Uptime = function() return NOW end
api.After = function(_, fn) fn() end
api.QuestGreenRange = function() return 7 end
api.QuestDifficulty = function() return nil end
api.MaxLevel = function() return 60 end
api.HasBit = function(mask, b) return math.floor(mask / b) % 2 == 1 end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
ns.MapPins.renderer =
  { Clear = function() end, Draw = function() end, Highlight = function() end, SetLines = function() end }
TauracleJournal = nil
ns.Journal:Init()
local journal = {}
ns.Journal.Append = function(_, kind, subject, data)
  journal[#journal + 1] = { kind = kind, subject = tostring(subject), data = data }
end
ns.Journal.AppendChanged = ns.Journal.Append

api.MapToWorld = function(uiMapId, x, y)
  local m = uiMapId and __maps[uiMapId]
  if not (m and x and y) then return nil end
  return m[3] - m[1] * x, m[4] - m[2] * y, m[5]
end
api.MapPosFromWorld = function(_, x, y, uiMapId)
  local m = __maps[uiMapId]
  if not m then return nil end
  return (m[3] - x) / m[1], (m[4] - y) / m[2]
end
api.WorldToMap = function(instance, x, y, uiMapId)
  local m = __maps[uiMapId]
  if not (m and instance == m[5]) then return nil end
  local mx, my = (m[3] - x) / m[1], (m[4] - y) / m[2]
  if mx < 0 or mx > 1 or my < 0 or my > 1 then return nil end
  return mx, my
end
api.MapSize = function(uiMapId)
  local m = __maps[uiMapId]
  if m then return m[1], m[2] end
end

local player = { x = 0, y = 0, inst = -1, map = nil }
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return player.map end
api.PlayerMapPosition = function()
  if not player.map then return nil end
  return player.map, api.MapPosFromWorld(player.inst, player.x, player.y, player.map)
end
api.MapZone = function(uiMapId) return uiMapId end
api.MapName = function(uiMapId) return uiMapId and __names[uiMapId] or nil end
api.MapContinent = function(uiMapId)
  local m = uiMapId and __maps[uiMapId]
  return m and m[5]
end
api.SubZoneText = function() return "" end
api.AreaName = function() return nil end
api.WorldVector = function() return nil end
api.WorldVectorAt = function() return nil end

local log = { done = {}, inLog = {}, complete = {}, objectives = {}, level = 28 }
api.IsQuestCompleted = function(q) return log.done[q] == true end
api.IsQuestInLog = function(q) return log.inLog[q] == true end
api.IsQuestComplete = function(q) return log.complete[q] == true end
api.QuestObjectives = function(q)
  local out = {}
  if not log.inLog[q] then return out end
  for i, o in ipairs(log.objectives[q] or {}) do
    out[i] = { fulfilled = o.have or 0, required = o.need or 1, finished = o.done == true or log.complete[q] == true }
  end
  return out
end
api.QuestObjectiveDone = function(q, i)
  local o = api.QuestObjectives(q)[i]
  return o and o.finished
end
api.QuestObjectiveCount = function(q) return #api.QuestObjectives(q) end
api.QuestLogIds = function()
  local out = {}
  for q in pairs(log.inLog) do
    out[#out + 1] = q
  end
  table.sort(out)
  return out
end
api.PlayerLevel = function() return log.level end
api.PlayerXP = function() return log.xp or 0, log.max or 41400 end
api.HostileTarget = function() return false end
api.UnitInSight = function() return nil end
api.HearthReady = function() return false end
api.BindLocation = function() return nil end
api.BoundAt = function() return nil end
api.PlayerGhost = function() return false end
api.CorpsePoint = function() return nil end
api.OnTaxi = function() return false end
api.MacroSlot = function() return nil end
api.NameplateNpcIds = function() return {} end
api.ItemCount = function() return 0 end
api.GetCVar = function() return "1" end
api.SkillRank = function() return 0 end
api.KnowsSpell = function() return false end

local chains = {}
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "RestedXP",
  trust = "verified",
  probe = function() return true, "ok" end,
  provides = {
    RouteSource = {
      StepsFor = function(_, ctx)
        local key = ctx.variant .. ctx.faction .. ctx.class .. ctx.race
        chains[key] = chains[key] or Port.Chain(ns.GeneratedRoute.guides, ctx)
        return chains[key]
      end,
    },
  },
})
registry:Register(ns.SourceAdapters.TauracleData)
registry:Register(ns.SourceAdapters.NextStep)
registry:Register(ns.SourceAdapters.RestedXPTravel)
registry:Register(ns.SourceAdapters.Aggregate)
registry:Load()
ns.Sources = registry
ns.Flights.ready = true

ns.Facade.Quests = {
  Finished = function()
    local out = {}
    for q in pairs(log.inLog) do
      if log.complete[q] then out[#out + 1] = q end
    end
    table.sort(out)
    return out
  end,
  Xp = function(_, id, level)
    local a = ns.Sources:Ask("QuestSource", "Xp", id)
    local row = a and a.value
    return row and ns.QuestRules.Xp(row.xp, row.level, level or log.level, 60) or 0
  end,
  Player = function()
    return {
      level = log.level,
      raceBit = 32,
      classBit = 1024,
      faction = "Horde",
      done = api.IsQuestCompleted,
      inLog = api.IsQuestInLog,
      skill = function() return 0 end,
      knows = function() return false end,
      blacklist = {},
    }
  end,
  Tag = function() return nil end,
}

local skipped = {}
ns.RouteChoices = {
  Skipped = function() return skipped end,
  Excluded = function() return nil end,
  Note = function() return nil end,
  Forget = function() end,
}

local captured
local priority = Port.Priority
Port.Priority = function(input)
  local a, b, c = priority(input)
  captured = { input = input, step = a }
  return a, b, c
end

local function world(p)
  local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
  return x and { x = x, y = y, inst = inst } or nil
end

local function context(level)
  return { class = "DRUID", race = "Tauren", faction = "Horde", level = level, game = "FOREVER", variant = "standard" }
end

local function character(mode, saved)
  return { mode = mode or "fast", safe = false, schema = 1, flights = __flights, route = saved or {} }
end

function __assess(q, level, mode)
  TauracleCharacter = character(mode)
  log.level = level
  ns.ThreatHolds:Forget()
  local a = ns.ThreatHolds:Assess(q, level)
  if not a then return {} end
  local adds = {}
  for i, add in ipairs(a.pull.adds) do
    adds[i] = { id = add.mob.id, name = add.mob.name, level = ns.Threat.Level(add.mob, a.pull.target.maxLevel) }
  end
  return { held = a.held == true, back = a.back, score = a.score, text = a.text, adds = adds }
end

function __element(kind, q, level)
  TauracleCharacter = character()
  log.done, log.inLog, log.complete, log.objectives, log.level = {}, {}, {}, {}, level
  ns.ThreatHolds:Forget()
  local _, ctx, st = route:Window()
  local status, why = Port.Element({ kind = kind, questId = q }, ctx, st)
  local back = st:Held(q)
  return { status = status, why = why, back = back, gray = type(back) == "number" and st:GrayAt(q, back) or nil }
end

__harness = { log = log, player = player, skipped = skipped, journal = function() return journal end, world = world }

local function setupQuestLog(s)
  log.done, log.inLog, log.complete, log.objectives = {}, {}, {}, {}
  log.level, log.xp, log.max = s.level or 28, s.xp, s.max
  for _, q in ipairs(s.log or {}) do
    log.inLog[q.id] = true
    if q.complete then log.complete[q.id] = true end
    log.objectives[q.id] = q.objectives
  end
  if s.mark and s.doneBeforeMark ~= false then
    local steps = Port.Chain(ns.GeneratedRoute.guides, context(log.level))
    for i = 1, (Port.Find(steps, s.mark) or 1) - 1 do
      for _, e in ipairs(steps[i].elements) do
        if e.questId and not log.inLog[e.questId] then log.done[e.questId] = true end
      end
    end
  end
  for _, q in ipairs(s.done or {}) do
    log.done[q], log.inLog[q], log.complete[q] = true, nil, nil
  end
  for _, q in ipairs(s.undone or {}) do
    log.done[q] = nil
  end
end

local function setupCharacter(s)
  for k in pairs(skipped) do
    skipped[k] = nil
  end
  for k, v in pairs(s.skipped or {}) do
    skipped[k] = v
  end
  local red = {}
  for _, q in ipairs(s.red or {}) do
    red[q] = true
  end
  for _, q in ipairs(s.waits or {}) do
    red[q] = "waits"
  end
  TauracleCharacter = character(s.mode, { mark = { standard = { id = s.mark } }, abandoned = {}, red = red })
  local before = {}
  for k, v in pairs(s.settings or {}) do
    before[k] = ns.Settings:Get(k)
    ns.Settings:Set(k, v)
  end
  return before
end

local function populateCurrent(out, cur)
  if not cur then return end
  out.shown, out.inserted, out.reason, out.label = cur.value.id, cur.inserted == true, cur.value.reason, cur.value.label
  out.notes = cur.value.notes
  out.guided = cur.guided and cur.guided.id or cur.value.id
  local pt = route:Point(cur.value)
  out.shownMap = pt and pt.uiMapId
  out.plan = route.plan and { kind = route.plan.kind, to = route.plan.to, text = route.plan.text }
  out.later = cur.later and cur.later.text
  out.skipped = {}
  for i, sk in ipairs(cur.skipped or {}) do
    out.skipped[i] = sk.id .. "=" .. sk.why
  end
  out.waiting = {}
  for i, wt in ipairs(cur.waiting or {}) do
    out.waiting[i] = wt.id or tostring(wt.questId)
  end
end

local function populateCaptured(out, input)
  out.maps = {}
  for m in pairs(input.maps or {}) do
    out.maps[#out.maps + 1] = m
  end
  out.work, out.turnins, out.red = {}, {}, {}
  for _, w in ipairs(input.work or {}) do
    out.work[#out.work + 1] = {
      questId = w.questId,
      map = w.point and w.point.uiMapId,
      perMinute = w.perMinute,
      bar = w.bar,
      why = w.why,
      yards = math.floor(ns.RouteGuide.Detour(input.player, w.world, input.step)),
    }
  end
  for _, t in ipairs(input.turnins or {}) do
    out.turnins[#out.turnins + 1] = { questId = t.questId, map = t.point and t.point.uiMapId }
  end
  for _, r in ipairs(input.red or {}) do
    out.red[#out.red + 1] =
      { questId = r.questId, map = r.point and r.point.uiMapId, x = r.point and r.point.x, y = r.point and r.point.y }
  end
end

local function populateJournalAndRed(out)
  for _, j in ipairs(journal) do
    if j.kind == "route-fill" or j.kind == "route-offer" or j.kind == "threat-hold" or j.kind == "route-skip" then
      out.journal[#out.journal + 1] = j
    end
  end
  out.savedRed = {}
  for q in pairs(TauracleCharacter.route.red or {}) do
    out.savedRed[#out.savedRed + 1] = q
  end
  table.sort(out.savedRed)
end

function __run(s)
  setupQuestLog(s)
  local before = setupCharacter(s)
  ns.ThreatHolds:Forget()
  ns.ThreatHolds.journaled = {}
  chains = {}
  local p = world(s.at)
  player.x, player.y, player.inst, player.map = p.x, p.y, p.inst, s.at.uiMapId
  NOW = NOW + 100
  captured = nil
  route.lastId = false
  route.current = nil
  journal = {}
  local worth = Port.Worth
  if s.worthAll then Port.Worth = function() return true end end
  local ok, err = pcall(route.Refresh, route)
  Port.Worth = worth
  local out = { ok = ok, err = not ok and tostring(err) or nil, journal = {} }
  populateCurrent(out, route.current)
  if captured then populateCaptured(out, captured.input) end
  populateJournalAndRed(out)
  for k, v in pairs(before) do
    ns.Settings:Set(k, v)
  end
  return out
end
