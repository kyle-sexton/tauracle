-- Loads last. When this addon's save file is ready it opens the Journal, binds the settings store (AceDB-3.0 over
-- the account-wide TauracleAccountSettings, else an in-memory one) and moves the old feature switches into it, and probes every source, so slices
-- can ask sources from their PLAYER_LOGIN handlers; the load is recorded, with the Lua error count, once the
-- player is in the world (errors = Tauracle's own failures, caught by ClientApi.Protect). It also wires the
-- /taur command. Events:Attach hands the events to the game; the boot trace (Core/Boot.lua) gets the
-- load milestones.
local addonName, ns = ...

local api = ns.ClientApi

ns.Events:On("ADDON_LOADED", function(name)
  if name ~= addonName then return end
  ns.Boot:Flush()
  ns.Boot:Step("addon-loaded")
  api.OnError = function(where, message) ns.Journal:Append("error", where, { message = message }) end
  ns.Journal:Init()
  for _, event in ipairs(ns.Events.skipped) do ns.Journal:Append("unknown-event", event, {}) end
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

-- Each /taur command answers in the Tauracle window (Features/Window/Service.lua), on the tab
-- WindowModels.COMMAND_TABS names: a live tab just opens, any other output is that tab's report.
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

-- /taur check gear: what a hover journals, for every item in reach (Features/Gear/Tooltip.lua).
function commands.check(what)
  if what ~= "gear" then return report("dump", "Check", { "/taur check gear" }) end
  ns.GearCheck:Start()
  open("check")
end

-- /taur train: what the trainer can teach now, journalled. /taur talents: the plan's next steps.
function commands.train()
  ns.Facade.Training:Report()
  open("train")
end

function commands.talents() open("talents") end

-- /taur route preview <level>: the next three steps as if the player were that level, journalled.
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

-- The route's current step, as the Now tab shows it, or nil.
local function currentStep()
  local current = ns.Facade.Route and ns.Facade.Route:Current()
  return current and current.value
end

-- The route and the window drawn again after a choice changed which step comes next.
local function rerouted()
  local route = ns.Facade.Route
  route.lastId = false
  route:Refresh()
  open("route")
end

-- /taur route skip | unskip | exclude | include <uiMapId>: set the current step or its zone aside, or take that back
-- (Features/Route/Choices.lua).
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

-- /taur route: the Now tab, whose route step is what the route line shows.
function commands.route(sub, arg)
  if sub == "preview" then return preview(arg) end
  if CHOICES[sub] and ns.RouteChoices then
    CHOICES[sub](arg)
    return rerouted()
  end
  open("route")
end

-- /taur note <text>: the note on the current route step (no text removes it).
function commands.note(_, _, rest)
  local step = currentStep()
  if not (step and ns.RouteChoices) then return report("note", "Note", { "No route step to note now." }) end
  ns.RouteChoices:SetNote(step, rest)
  open("note")
end

-- /taur share clear: forgets the spots other players shared (Features/Quests/Share.lua).
function commands.share(what)
  if what ~= "clear" or not ns.QuestShare then return report("share", "Shared spots", { "/taur share clear" }) end
  local count = ns.QuestShare:Clear()
  if ns.QuestObjectives then ns.QuestObjectives:Refresh() end
  report("share", "Shared spots", { string.format("Cleared %d spots other players shared.", count) })
end

-- /taur why <questId>: why a quest is or is not on the map, rule by rule (Features/Quests/Rules.lua).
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

-- /taur orphans: the Quests tab, which lists the quests in the log the route no longer uses, journalled here.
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

-- /taur options: the Settings tab. /taur status: the Tools tab, which lists each source's state.
function commands.options() open("options") end
function commands.status() open("status") end

local USAGE = { "/taur [now | training | gear | quests | gathering | log | tools | settings]",
  "/taur status | setup | combat [undo | preview | layout apply | layout undo] | train | talents | route [preview <level>] | why <questId> | orphans | check gear | dump quests [uiMapId | all] | dump api",
  "/taur route skip | unskip | exclude | include <uiMapId> | note [text] | share clear" }

-- Guarded: a /reload after an update that added the window's files, before a client restart loads them, must still
-- reach Events:Attach below.
local tabs = {}
for _, tab in ipairs(ns.WindowModels and ns.WindowModels.TABS or {}) do tabs[tab.id] = true end

ns.Commands = {}

--- Runs a /taur line: a command, a tab's name (that tab), or nothing (the window, as the minimap button opens it).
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
