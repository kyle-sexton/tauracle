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

local commands = {}

-- /taur dump quests [uiMapId]: saves the decoded quest rows for a map, for test fixtures (tools/snapshot.mjs).
-- /taur dump quests all: every map's quests and hostile NPCs into TauracleDump (Features/Quests/Dump.lua).
function commands.dump(what, uiMapId)
  if what ~= "quests" then return api.Print("Tauracle: /taur dump quests [uiMapId | all]") end
  if uiMapId == "all" then return ns.QuestDump:Start() end
  local map = tonumber(uiMapId) or api.PlayerMapId()
  local answer = ns.Sources:Ask("QuestSource", "QuestsOn", map)
  local rows = answer and answer.value or {}
  ns.Journal:Append("dump-quests", "map:" .. tostring(map), { uiMapId = map, rows = rows })
  api.Print(string.format("Tauracle: saved %d quests for map %s. /reload to write them to disk.", #rows, tostring(map)))
end

-- /taur check gear: what a hover journals, for every item in reach (Features/Gear/Tooltip.lua).
function commands.check(what)
  if what ~= "gear" then return api.Print("Tauracle: /taur check gear") end
  ns.GearCheck:Start()
end

-- /taur train: what the trainer can teach now. /taur talents: the plan's next steps.
function commands.train() ns.Facade.Training:Report() end

function commands.talents()
  for _, text in ipairs(ns.Facade.Talents:PlanLines(8)) do api.Print("Tauracle: " .. text) end
end

-- /taur route preview <level>: the next three steps as if the player were that level, journalled.
local function preview(level)
  local route = ns.Facade.Route
  level = tonumber(level) or api.PlayerLevel() or 1
  local upcoming, ctx, st = route:Preview(level)
  if #upcoming == 0 then return api.Print("Tauracle: no route step at level " .. level .. ".") end
  for i, item in ipairs(upcoming) do
    api.Print(string.format("Tauracle: %d. %s (%s)", i, item.step.id, item.step.variant))
    api.Print(ns.RouteLine.Text(route:View(item.step, ctx, st)))
  end
  api.Print("Tauracle: /reload to save the preview to the Journal.")
end

-- /taur route: the next route step, as the route line shows it.
function commands.route(sub, arg)
  if sub == "preview" then return preview(arg) end
  local route = ns.Facade.Route
  local current = route:Current()
  if not current and route:Loading() then return api.Print("Tauracle: route loading.") end
  if not current then
    return api.Print("Tauracle: no route step (mode " .. ns.Plan:Mode() .. ", RestedXP " .. tostring(ns.Sources:Status("RestedXP"))
      .. ", Aggregate " .. tostring(ns.Sources:Status("Aggregate")) .. ")")
  end
  api.Print("Tauracle: " .. current.value.id)
  api.Print(ns.RouteLine.Text(route:View(current.value)))
end

-- /taur why <questId>: why a quest is or is not on the map, rule by rule (Features/Quests/Rules.lua).
function commands.why(id)
  local questId = tonumber(id)
  if not questId then return api.Print("Tauracle: /taur why <questId>") end
  local q, reasons = ns.Facade.Quests:Why(questId)
  if not q then return api.Print("Tauracle: no source knows quest " .. questId .. ".") end
  if #reasons == 0 then return api.Print(string.format("Tauracle: %s (%d) is available to you.", q.name, questId)) end
  for _, why in ipairs(reasons) do api.Print(string.format("Tauracle: %s (%d) %s: %s.", q.name, questId, why[1], why[2])) end
end

-- /taur orphans: the quests in the log the route no longer uses; abandoning one is yours to do.
function commands.orphans()
  local ids = ns.Facade.Route:Orphans()
  if #ids == 0 then return api.Print("Tauracle: every quest in your log is on the route.") end
  for _, id in ipairs(ids) do
    local answer = ns.Sources:Ask("QuestSource", "Quest", id)
    api.Print(string.format("Tauracle: not on the route: %s (%d)", answer and answer.value.name or "?", id))
  end
  ns.Journal:Append("route-orphans", "log", { count = #ids, first = ids[1] })
end

-- /taur setup: the first-login wizard again (spec and goal).
function commands.setup() ns.Facade.Onboarding:Open() end

-- /taur (bare) or /taur options: the options panel.
function commands.options() ns.Facade.Options:Open() end

-- /taur status: each source's state.
function commands.status()
  for _, id in ipairs(ns.Sources.order) do api.Print("Tauracle: " .. id .. " " .. tostring(ns.Sources:Status(id))) end
end

api.RegisterSlash("TAURACLE", "/taur", function(input)
  local words = {}
  for word in string.gmatch(input or "", "%S+") do words[#words + 1] = word end
  local command = commands[words[1] or "options"]
  if command then command(words[2], words[3]) else api.Print("Tauracle: /taur [options] | status | setup | train | talents | route [preview <level>] | why <questId> | orphans | check gear | dump quests [uiMapId | all]") end
end)

ns.Events:Attach()
ns.Boot:Step("Core\\Bootstrap.lua")
