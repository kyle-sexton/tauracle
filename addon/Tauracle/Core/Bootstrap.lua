local addonName, ns = ...

local api = ns.ClientApi

local blockedBeforeJournal = {}

local function blockedAction(event)
  local macro = string.find(event, "^MACRO_") ~= nil
  return function(first, second)
    local active, before = api.HandlerTrace()
    local data = api.BlockedContext()
    data.addon, data.call = (not macro) and first or nil, (macro and first or second) or "?"
    data.handler, data.before = active, before
    ns.Boot:Step("blocked:" .. tostring(data.addon) .. ":" .. data.call)
    if ns.Journal.store then ns.Journal:Append("blocked-action", event, data) else blockedBeforeJournal[#blockedBeforeJournal + 1] = { event, data } end
  end
end

for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "MACRO_ACTION_BLOCKED", "MACRO_ACTION_FORBIDDEN" }) do
  ns.Events:On(event, blockedAction(event))
end

ns.Events:On("ADDON_LOADED", function(name)
  if name ~= addonName then return end
  ns.Boot:Flush()
  ns.Boot:Step("addon-loaded")
  ns.Boot:Step(ns.Boot.DataLine(api.Global("TauracleData"), api.AddOnMemoryKB("Tauracle_Data")))
  api.OnError = function(where, message) ns.Journal:Append("error", where, { message = message }) end
  ns.Journal:Init()
  for _, event in ipairs(ns.Events.skipped) do ns.Journal:Append("unknown-event", event, {}) end
  for _, event in ipairs(ns.Events.restricted) do ns.Journal:Append("restricted-event", event, {}) end
  for _, early in ipairs(blockedBeforeJournal) do ns.Journal:Append("blocked-action", early[1], early[2]) end
  blockedBeforeJournal = {}
  local aceDB = api.Library("AceDB-3.0")
  if not aceDB then ns.Boot:Step("missing:AceDB-3.0") end
  local adapters = ns.SettingsAdapters
  ns.Settings:Use(aceDB and adapters.AceDB.New(aceDB, "TauracleAccountSettings") or adapters.Memory.New(),
    ns.Settings.CombatDeferred, ns.Settings.Journaled)
  local moved = ns.Settings:Migrate(ns.Plan:Character())
  if moved > 0 then ns.Journal:Append("settings-migrated", "features", { moved = moved }) end
  local registry = ns.SourceRegistry.New()
  local ids = {}
  for id in pairs(ns.SourceAdapters or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do registry:Register(ns.SourceAdapters[id]) end
  registry:Load()
  ns.Sources = registry
end)

ns.Events:On("PLAYER_LOGIN", function() ns.Boot:Step("player-login") end)

ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if not (isLogin or isReload) then return end
  ns.Boot:Step("entering-world")
  ns.Journal:Append("load", api.PlayerName() or "?", {
    class = api.PlayerClass(), level = api.PlayerLevel(), sources = #ns.Sources.order, errors = api.ErrorCount(),
    wizardDone = ns.Plan:WizardDone(), spec = ns.Plan:Spec(), mode = ns.Plan:Mode(), safe = ns.Plan:Safe(),
    plan = ns.GeneratedPlan and ns.GeneratedPlan.refreshedAt,
  })
end)

local commands = {}

local function window() return ns.Facade.Window end
local function tabFor(name) return ns.WindowModels and ns.WindowModels.COMMAND_TABS[name] end
local function open(name) window():Open(tabFor(name)) end
local function report(name, title, lines) window():Report(tabFor(name), title, lines) end

-- /taur dump api: journals (kind api) which quest map and objective functions this client has, by type().
local function dumpApi()
  local data, lines = {}, {}
  for i, probe in ipairs(api.QuestApiTypes()) do
    data[probe[1]] = probe[2]
    lines[i] = probe[1] .. ": " .. probe[2]
  end
  ns.Journal:Append("api", "quest-map", data)
  report("dump", "Game API", lines)
end

-- /taur dump quests [uiMapId]: saves the decoded quest rows for a map, for test fixtures (tools/snapshot.mjs).
-- /taur dump quests all: every map's quests and hostile NPCs into TauracleDump (Features/Quests/Dump.lua).
function commands.dump(what, uiMapId)
  if what == "api" then return dumpApi() end
  if what ~= "quests" then return report("dump", "Dump", { "/taur dump quests [uiMapId | all] | dump api" }) end
  if uiMapId == "all" then
    open("dump")
    return ns.QuestDump:Start()
  end
  local map = tonumber(uiMapId) or api.PlayerMapId()
  local answer = ns.Sources:Ask("QuestSource", "QuestsOn", map)
  local rows = answer and answer.value or {}
  ns.Journal:Append("dump-quests", "map:" .. tostring(map), { uiMapId = map, rows = rows })
  report("dump", "Dump", { string.format("Saved %d quests for map %s. /reload to write them to disk.", #rows, tostring(map)) })
end

function commands.check(what)
  if what ~= "gear" then return report("dump", "Check", { "/taur check gear" }) end
  ns.GearCheck:Start()
  open("check")
end

function commands.train()
  ns.Facade.Training:Report()
  open("train")
end

function commands.talents() open("talents") end

local function preview(level)
  local route = ns.Facade.Route
  level = tonumber(level) or api.PlayerLevel() or 1
  local upcoming, ctx, st = route:Preview(level)
  local title = "Route preview at level " .. level
  if #upcoming == 0 then return report("route", title, { "No route step at level " .. level .. "." }) end
  local lines = {}
  for i, item in ipairs(upcoming) do
    lines[#lines + 1] = string.format("%d. %s (%s)", i, item.step.id, item.step.variant)
    lines[#lines + 1] = ns.RouteLine.Text(route:View(item.step, ctx, st))
  end
  report("route", title, lines)
end

local function currentStep()
  local current = ns.Facade.Route and ns.Facade.Route:Current()
  return current and current.value
end

local function rerouted()
  local route = ns.Facade.Route
  route.lastId = false
  route:Refresh()
  open("route")
end

local CHOICES = {
  skip = function() return ns.RouteChoices:Skip(currentStep()) end,
  unskip = function() return ns.RouteChoices:Unskip() end,
  exclude = function()
    local step = currentStep()
    local map = step and step.point and step.point.uiMapId
    return map and ns.RouteChoices:Exclude(map, api.MapName(map))
  end,
  include = function(arg) return ns.RouteChoices:Include(tonumber(arg)) end,
}

function commands.route(sub, arg)
  if sub == "preview" then return preview(arg) end
  if CHOICES[sub] and ns.RouteChoices then
    CHOICES[sub](arg)
    return rerouted()
  end
  open("route")
end

function commands.note(_, _, rest)
  local step = currentStep()
  if not (step and ns.RouteChoices) then return report("note", "Note", { "No route step to note now." }) end
  ns.RouteChoices:SetNote(step, rest)
  open("note")
end

function commands.share(what)
  if what ~= "clear" or not ns.QuestShare then return report("share", "Shared spots", { "/taur share clear" }) end
  local count = ns.QuestShare:Clear()
  if ns.QuestObjectives then ns.QuestObjectives:Refresh() end
  report("share", "Shared spots", { string.format("Cleared %d spots other players shared.", count) })
end

function commands.why(id)
  local questId = tonumber(id)
  if not questId then return report("why", "Why", { "Give a quest id: /taur why <questId>" }) end
  local q, reasons = ns.Facade.Quests:Why(questId)
  local title = "Why quest " .. questId
  if not q then return report("why", title, { "No source knows quest " .. questId .. "." }) end
  if #reasons == 0 then return report("why", title, { string.format("%s (%d) is available to you.", q.name, questId) }) end
  local lines = {}
  for i, why in ipairs(reasons) do lines[i] = string.format("%s (%d) %s: %s.", q.name, questId, why[1], why[2]) end
  report("why", title, lines)
end

function commands.orphans()
  local ids = ns.Facade.Route:Orphans()
  ns.Journal:Append("route-orphans", "log", { count = #ids, first = ids[1] })
  open("orphans")
end

-- /taur setup: the first-login wizard again (spec and goal). /taur combat: the combat setup offer again; /taur combat
-- undo: the bars as they were before the last setup; /taur combat preview: the bar layout by role, shown only;
-- /taur combat layout apply | undo: makes the changes the preview showed, or puts back the last apply.
function commands.setup() ns.Facade.Options:RunSetupAgain() end
function commands.combat(what, how)
  if what == "undo" then return ns.Facade.CombatSetup:Undo() end
  if what == "preview" then return ns.Facade.BarLayout:Preview() end
  if what == "layout" and how == "apply" then return ns.Facade.BarLayout:Apply() end
  if what == "layout" and how == "undo" then return ns.Facade.BarLayout:Undo() end
  ns.Facade.Options:CombatSetupAgain()
end

function commands.options() open("options") end
function commands.status() open("status") end

local USAGE = { "/taur [now | training | gear | quests | gathering | log | tools | settings]",
  "/taur status | setup | combat [undo | preview | layout apply | layout undo] | train | talents | route [preview <level>] | why <questId> | orphans | check gear | dump quests [uiMapId | all] | dump api",
  "/taur route skip | unskip | exclude | include <uiMapId> | note [text] | share clear" }

local tabs = {}
for _, tab in ipairs(ns.WindowModels and ns.WindowModels.TABS or {}) do tabs[tab.id] = true end

ns.Commands = {}

function ns.Commands.Run(input)
  local words = {}
  for word in string.gmatch(input or "", "%S+") do words[#words + 1] = word end
  local name = words[1] and string.lower(words[1])
  if not name then return window():Toggle() end
  if tabs[name] then return window():Open(name) end
  local command = commands[name]
  if command then return command(words[2], words[3], string.match(input, "^%s*%S+%s*(.-)%s*$")) end
  window():Report("tools", "Commands", USAGE)
end

api.RegisterSlash("TAURACLE", "/taur", ns.Commands.Run)
api.NameBinding("TAURACLE_WINDOW", "Open or close the Tauracle window")

ns.Events:Attach()
ns.Boot:Step("Core\\Bootstrap.lua")
