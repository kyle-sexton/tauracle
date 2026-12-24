local _, ns = ...

local api = ns.ClientApi
local Context = ns.Facade.Context

local DEBOUNCE, INSPECT_WAIT, INSPECT_TRIES = 1, 5, 2

local live = { specs = {}, tried = {} }
Context.live = live

local function roles() return ns.GeneratedPlan and ns.GeneratedPlan.barRoles end

local function setting(key) return ns.Settings:Option(key) and ns.Settings:Get(key) or nil end

local function tabOf()
  local lead
  for _, t in ipairs(api.TalentTabs() or {}) do
    if (t.points or 0) > 0 and (not lead or t.points > lead.points) then lead = t end
  end
  return lead and lead.name
end

function Context:Read()
  local snap, r, tab = api.GroupSnapshot(), roles(), tabOf()
  local ctx = Context.Classify(snap, r, live.specs)
  local resolved, key = Context.Resolve(ctx, r, api.PlayerClass(), tab)
  local eff = Context.Effective(setting("playMode"), setting("playProfile"), ns.Features:IsOn("autoMode"), resolved)
  return { snap = snap, ctx = ctx, resolved = resolved, key = key, eff = eff, tab = tab }
end

local function signature(read)
  return table.concat({ read.ctx.kind, tostring(read.ctx.tank), tostring(read.eff.mode), read.eff.by }, ",")
end

local function entry(read, edits, edited, why)
  return {
    context = Context.Label(read.ctx, roles()),
    size = read.ctx.size,
    mode = read.eff.mode or "none",
    by = read.eff.by,
    key = read.key or "none",
    spec = read.tab or "none",
    edits = edits or 0,
    macros = edited or "",
    why = why or "",
  }
end

local inspectNext

function Context:Settle(reason)
  local read = self:Read()
  ns.Plan:UseAuto(read.eff.by == "auto" and read.resolved or nil)
  self.current = read
  self:Paint()
  inspectNext()
  local sig = signature(read)
  if sig == live.applied then return read end
  local first = live.applied == nil
  live.applied = sig
  if first then
    ns.Journal:AppendChanged("mode-switch", "load", entry(read, 0, "", "load"), sig)
    return read
  end
  local cs = ns.Facade.CombatSetup
  local edits, edited, why
  if cs and cs.SyncBodies then
    edits, edited = cs:SyncBodies()
    if edits == nil then
      why, edited = edited, ""
    end
  else
    why = "no combat setup"
  end
  ns.Journal:Append("mode-switch", tostring(reason), entry(read, edits, edited, why))
  return read
end

local deferred = false
local queueSettle = api.Coalesced(DEBOUNCE, function()
  if deferred then return end
  deferred = true
  ns.CombatQueue:Run(function()
    deferred = false
    Context:Settle(Context.reason)
  end)
end)
function Context:Queue(reason)
  self.reason = reason
  queueSettle()
end

local function finishRead()
  api.InspectDone()
  live.reading = nil
end

inspectNext = function()
  local current = Context.current
  if live.reading or not current or api.InCombat() then return end
  for _, m in ipairs(Context.InspectWanted(current.snap, roles(), live.specs, live.tried, INSPECT_TRIES)) do
    live.tried[m.guid] = (live.tried[m.guid] or 0) + 1
    if api.InspectStart(m.unit) then
      local guid = m.guid
      live.reading = { unit = m.unit, guid = guid, classId = m.classId }
      api.After(INSPECT_WAIT, function()
        if live.reading and live.reading.guid == guid then
          finishRead()
          inspectNext()
        end
      end)
      return
    end
  end
end

ns.Events:On("INSPECT_READY", function(guid)
  local r = live.reading
  if not r or api.plain(guid) ~= r.guid then return end
  local spec = api.InspectSpec(r.unit)
  finishRead()
  if spec then
    local name, role = api.SpecInfo(r.classId, spec)
    live.specs[r.guid] = { id = spec, name = name, role = role }
    Context:Queue("inspect")
  end
  inspectNext()
end)

function Context:LineText()
  local read = self.current
  return read and Context.Line(read.eff, read.ctx, roles())
end

function Context:Paint()
  if ns.RouteLine and ns.RouteLine.SetMode then ns.RouteLine:SetMode(self:LineText()) end
  local window = ns.Facade.Window
  if window then window:Refresh() end
end

function Context:NextChoice()
  ns.Settings:Set("playMode", Context.Next(setting("playMode") or "auto", Context.Choices(roles(), api.PlayerClass())))
end

function Context:NowSections()
  local line = self:LineText()
  if not line then return {} end
  local lines =
    { line, "Next mode cycles Auto, Solo, Group and your profiles; Settings, Combat turns auto switching off." }
  local cs = ns.Facade.CombatSetup
  local s = ns.Plan:Character().combatSetup
  if not (cs and ns.Features:IsOn("combatSetup") and type(s) == "table" and s.confirmed) then
    lines[#lines + 1] = "The macros change once combat setup is done."
  end
  return {
    {
      title = "Play mode",
      lines = lines,
      actions = { { label = "Next mode", run = api.Protect("ContextNext", function() Context:NextChoice() end) } },
    },
  }
end

local function settleSoon()
  ns.CombatQueue:Run(function() Context:Settle("setting") end)
end

ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if isLogin or isReload then
    return ns.CombatQueue:Run(function() Context:Settle("load") end)
  end
  Context:Queue("zone")
end)
for _, event in ipairs({
  "GROUP_ROSTER_UPDATE",
  "PLAYER_ROLES_ASSIGNED",
  "ZONE_CHANGED_NEW_AREA",
  "PLAYER_TALENT_UPDATE",
  "CHARACTER_POINTS_CHANGED",
}) do
  ns.Events:On(event, function() Context:Queue(event) end)
end
ns.Settings:OnChange("playMode", settleSoon)
ns.Settings:OnChange("playProfile", settleSoon)
ns.Features:OnChange("autoMode", settleSoon)

ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if window then window:Extend("now", function() return Context:NowSections() end) end
end)

ns.Boot:Step("Features\\Context\\Live.lua")
