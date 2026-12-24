local ns = __ns
local api = ns.ClientApi
local route = ns.Facade.Route

local function fake()
  local o = { shown = false }
  o.SetText = function(self, t) self.text = t end
  o.Show = function(self) self.shown = true end
  o.Hide = function(self) self.shown = false end
  o.IsShown = function(self) return self.shown end
  o.CreateFontString = function() return fake() end
  o.CreateTexture = function() return fake() end
  return setmetatable(o, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake() end
api.Global = function(name) return name == "TauracleData" and TauracleData or fake() end
api.InCombat = function() return false end
api.PlayerFaction = function() return __faction end
api.PlayerClass = function() return H.class end
api.PlayerRaceFile = function() return H.race end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerClassId = function() return nil end
api.PlayerRaceId = function() return nil end
api.QuestGreenRange = function() return 7 end
api.QuestDifficulty = function() return nil end
api.Now = function() return H.now end
api.After = function(_, fn) fn() end
api.GetCVar = function() return "1" end
api.NameplateNpcIds = function() return {} end
api.UnitInSight = function() return nil end
api.TalkingNpcId = function() return nil end
api.HostileTarget = function() return H.hostile end
api.OnTaxi = function() return false end
api.MacroSlot = function() return nil end
api.ItemCount = function() return 0 end
api.HearthReady = function() return false end
api.BindLocation = function() return nil end
api.BoundAt = function() return false end
api.AreaName = function() return nil end
api.SubZoneText = function() return "" end
api.HasBit = function(mask, b) return math.floor(mask / b) % 2 == 1 end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
ns.Journal.Append = function() end
ns.Journal.AppendChanged = function() end
ns.Plan.Character = function() return TauracleCharacter end

local MAPS = __maps
api.MapToWorld = function(m, x, y)
  local r = m and MAPS[m]
  if not (r and x and y) then return nil end
  return r.left - x * r.w, r.top - y * r.h, r.inst
end
local function toMap(inst, wx, wy, m)
  local r = m and MAPS[m]
  if not (r and wx and wy) or (inst and inst ~= r.inst) then return nil end
  return (r.left - wx) / r.w, (r.top - wy) / r.h
end
api.MapPosFromWorld = function(inst, x, y, m) return toMap(inst, x, y, m) end
api.WorldToMap = function(inst, x, y, m) return toMap(inst, x, y, m) end
api.MapZone = function(m)
  local r = MAPS[m]
  return r and r.type == 3 and m or nil
end
api.MapType = function(m)
  local r = MAPS[m]
  return r and r.type
end
api.MapName = function(m)
  local r = MAPS[m]
  return r and r.name or (m and tostring(m))
end
api.MapContinent = function(m)
  local r = MAPS[m]
  return r and r.inst
end

H = { class = "DRUID", race = "Tauren", now = 1000, hostile = false, P = {} }
api.PlayerWorldPosition = function() return H.P.x, H.P.y, H.P.inst end
api.PlayerMapId = function() return H.P.map end
api.PlayerMapPosition = function() return H.P.map, H.P.mx, H.P.my end

local qs = ns.SourceAdapters.TauracleData.provides.QuestSource
H.done, H.inLog, H.complete, H.objDone = {}, {}, {}, {}
api.IsQuestCompleted = function(q) return H.done[q] == true end
api.IsQuestInLog = function(q) return H.inLog[q] == true end
api.IsQuestComplete = function(q) return H.complete[q] == true end
api.QuestObjectiveDone = function(q, i) return H.complete[q] == true or (H.objDone[q] and H.objDone[q][i]) == true end
api.QuestObjectiveCount = function(q)
  local i = qs:Quest(q)
  return math.max(1, #(i and i.objectives or {}))
end
api.QuestObjectives = function(q)
  local out = {}
  for i = 1, api.QuestObjectiveCount(q) do
    local f = api.QuestObjectiveDone(q, i)
    out[i] = { fulfilled = f and 1 or 0, required = 1, finished = f }
  end
  return out
end
api.PlayerLevel = function() return H.level or 30 end
api.PlayerXP = function() return 1000, 50000 end
local reg = ns.SourceRegistry.New()
reg:Register(ns.SourceAdapters.RestedXP)
reg:Register(ns.SourceAdapters.TauracleData)
reg:Register(ns.SourceAdapters.NextStep)
reg:Register(ns.SourceAdapters.RestedXPTravel)
reg:Load()
ns.Sources = reg
ns.RouteChoices = {
  Skipped = function() return {} end,
  Excluded = function() return nil end,
  Note = function() return nil end,
  Forget = function() end,
}

function H.stand(m, x, y)
  H.P.x, H.P.y, H.P.inst = api.MapToWorld(m, x, y)
  H.P.map, H.P.mx, H.P.my = m, x, y
end

function H.step(id, variant)
  local lists = { ns.GeneratedRoute and ns.GeneratedRoute.guides or {} }
  local agg = ns.GeneratedAggregate and ns.GeneratedAggregate.factions and ns.GeneratedAggregate.factions[__faction]
  if agg then lists[#lists + 1] = agg end
  for _, guides in ipairs(lists) do
    for _, guide in ipairs(guides) do
      for i, step in ipairs((guide.variant == nil or guide.variant == (variant or "standard")) and guide.steps or {}) do
        if guide.name .. "#" .. (step.n or i) == id then
          step.id, step.guide, step.index, step.variant = id, guide.name, step.n or i, guide.variant
          return step
        end
      end
    end
  end
  error("no step " .. id)
end

function H.ready(q)
  local p = qs:Prerequisites(q)
  for _, list in ipairs(p and { p.group or {}, p.single or {} } or {}) do
    for _, id in ipairs(list) do
      H.done[id] = true
    end
  end
end

function H.point(step) return ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld) end

function H.yards(a, b)
  local ax, ay, ai = api.MapToWorld(a.uiMapId, a.x, a.y)
  local bx, by, bi = api.MapToWorld(b.uiMapId, b.x, b.y)
  if not (ax and bx) or ai ~= bi then return math.huge end
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

function H.ctx()
  local ctx = route:Context()
  ctx.class, ctx.race, ctx.faction = H.class, H.race, __faction
  return ctx
end

local function pt(p) return p and { uiMapId = p.uiMapId, instance = p.instance, x = p.x, y = p.y } or nil end

function H.aim(step)
  local a = route:Aim(step, H.ctx())
  return a and { point = pt(a.point), name = a.name, mode = a.mode, area = a.area, patrol = a.patrol } or nil
end

function H.guide(step)
  local g = route:Guide(step)
  return g and { kind = g.kind, text = g.text, arrow = pt(g.arrow), aim = g.aim } or nil
end
local function prevPoint(id, variant)
  local at = tonumber(id:match("#(%d+)$"))
  for k = at - 1, 1, -1 do
    local ok, p = pcall(H.step, (id:gsub("#%d+$", "#" .. k)), variant)
    if ok and p.point then return H.point(p) end
  end
end

local function begin(id, class, race, level, variant)
  H.class, H.race, H.level = class, race, level
  H.done, H.inLog, H.complete, H.objDone = {}, {}, {}, {}
  local s = H.step(id, variant)
  for _, e in ipairs(s.elements) do
    if e.questId then
      if e.kind == "accept" then
        H.ready(e.questId)
      else
        H.inLog[e.questId] = true
      end
      if e.kind == "turnin" then H.complete[e.questId] = true end
    end
  end
  return s
end

function H.probe(id, opts)
  opts = opts or {}
  local s = begin(id, opts.class or "DRUID", opts.race or "Tauren", opts.level or 30, opts.variant)
  local guide = H.point(s)
  local from = opts.from or (opts.atGuide and guide) or prevPoint(id, opts.variant)
  H.stand(from.uiMapId, from.x, from.y)
  local aim, plan = H.aim(s), H.guide(s)
  local function yards(p, to) return p and p.uiMapId and to and H.yards(p, to) or nil end
  local to = opts.near or guide
  return {
    guide = guide,
    aim = aim,
    plan = plan,
    aimYards = yards(aim and aim.point, to),
    arrowYards = yards(plan and plan.arrow, to),
    questId = s.elements[1] and s.elements[1].questId,
  }
end

function H.train(id, opts)
  local s = begin(id, "DRUID", "Tauren", opts.level or 28)
  local from = opts.from or H.point(s)
  H.stand(from.uiMapId, from.x, from.y)
  TauracleCharacter.flights = { seen = true, known = opts.known or {}, at = opts.at or {} }
  ns.Flights.ready = true
  local refresh = route.Refresh
  route.Refresh = function() end
  ns.Settings:Set("trainingStops", true)
  ns.Settings:Set("routeTurnIns", false)
  ns.Settings:Set("routeFlightPaths", false)
  ns.Settings:Set("classQuests", "off")
  route.Refresh = refresh
  ns.Facade.Training = {
    Priorities = function()
      return {
        key = { { spellId = 1079, level = 28 } },
        minor = {},
        keyNames = { "Rip" },
        minorNames = {},
        waited = 2,
        affordable = true,
        minorAffordable = false,
        priceText = "1g",
        needText = "0",
        keyCost = "1 skill, 1g",
        allCost = "1 skill, 1g",
        quests = {},
      }
    end,
  }
  local ctx = H.ctx()
  ctx.mark = { id = id }
  local current = route:Current(ctx)
  ns.Facade.Training = nil
  local v = current and current.value
  return v
      and {
        id = v.id,
        text = v.text,
        trip = v.trip,
        point = pt(v.point and { uiMapId = v.point.uiMapId, x = v.point.zx, y = v.point.zy }),
        town = v.fly and v.fly.town,
        fly = v.fly and v.fly.to,
        guided = current.guided and current.guided.id,
      }
    or nil
end
