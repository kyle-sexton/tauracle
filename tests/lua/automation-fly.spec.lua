-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Automation/Service.lua
-- loads: addon/Tauracle/Features/Automation/Route.lua
-- loads: addon/Tauracle/Features/Automation/Helpers.lua


-- The flight automation flies only where the guide's own `.fly` names (RestedXP's), never for a stop Tauracle put
-- ahead of the guide nor for a planned travel leg (owner, 2026-12-03: "this auto flight path shit is annoying").
-- Each case: a step kind, with or without a `.fly` on the guide's current part, and the node reachable or not.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local function s(t)
  t.elements, t.guards, t.warnings = t.elements or {}, t.guards or {}, t.warnings or {}
  return t
end
-- Quest 100 done; step 2 is a hint step (completewith next) before step 3, the current one, accepting 101.
local hint
-- The hint step's elements anew (the route table stays the one the RestedXP source read at load).
local function route()
  if hint then
    hint.elements = { { kind = "target", name = "Bragok" } }
    return
  end
  ns.GeneratedRoute = {
    rxp = { version = "spec", hash = "0" },
    guides = { { name = "1-10 Mulgore", faction = "Horde", variant = "standard", defaultfor = "Tauren", steps = {
      s({ point = { uiMapId = 1412, instance = 1, x = 1, y = 1, zx = 0.5, zy = 0.5, space = "world" }, elements = { { kind = "accept", questId = 100 } } }),
      s({ completewith = "next", elements = { { kind = "target", name = "Bragok" } } }),
      s({ elements = { { kind = "accept", questId = 101 } } }),
      s({ elements = { { kind = "accept", questId = 102 } } }),
    } } },
  }
  hint = ns.GeneratedRoute.guides[1].steps[2]
end
route()

local game, did = {}, {}
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return 5 end
api.PlayerXP = function() return 0, 1000 end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.MapPosFromWorld = function() return nil end
api.IsQuestCompleted = function(q) return q == 100 end
api.IsQuestInLog = function() return false end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.BoundAt = function() return false end
api.ModifierHeld = function() return game.ctrl == true end
api.TaxiNodes = function() return game.nodes end
api.FlyToNode = function(i) did[#did + 1] = "fly:" .. i return true end

TauracleCharacter, TauracleJournal = { mode = "fast" }, nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry
local E = ns.Events
local Route = ns.Facade.Route
local prioritize, note = Route.Prioritize, Route.FlightNote
local notes = {}
Route.FlightNote = function(_, text) notes[#notes + 1] = text end

local function flies()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "route-fly" then out[#out + 1] = e.subject .. ":" .. e.data.why end
  end
  return out
end

local NODES = {
  reachable = { { index = 1, name = "Camp Taurajo, The Barrens", kind = "CURRENT" }, { index = 3, name = "Thunder Bluff, Mulgore", kind = "REACHABLE" } },
  unreachable = { { index = 1, name = "Camp Taurajo, The Barrens", kind = "CURRENT" }, { index = 3, name = "Thunder Bluff, Mulgore", kind = "DISTANT" } },
}

-- The step kinds: the guide's own step, or a stop put ahead of it carrying its own flight (`fly.to`) or none.
local KINDS = {
  guide = nil,
  fp = { id = "tauracle:fp:11899", variant = "inserted", label = "Flight path", elements = { { kind = "fp", location = "Brackenwall Village" } },
    fly = { to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" } },
  train = { id = "tauracle:train:3034", variant = "inserted", label = "Train", elements = {}, fly = { to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" } },
  turnin = { id = "tauracle:turnin:6629", variant = "inserted", label = "Turn in", elements = {} },
}

local CASES = {
  -- { step kind, `.fly` on the guide's hint step, nodes, flights taken, route-fly journal, notes }
  { "guide", true, "reachable", { "fly:3" }, { "Thunder Bluff, Mulgore:guide" },
    { "Flying to Thunder Bluff, Mulgore: the guide's step says to fly there (hold Ctrl at the flight master to skip)" } },
  { "guide", true, "unreachable", {}, { "none:no-node" }, { "No flight taken: no path you know from this flight master goes to Thunder Bluff" } },
  { "guide", false, "reachable", {}, { "none:no-fly" }, {} },
  { "fp", true, "reachable", {}, { "none:inserted" }, {} },
  { "fp", false, "reachable", {}, { "none:inserted" }, {} },
  { "fp", false, "unreachable", {}, { "none:inserted" }, {} },
  { "train", true, "reachable", {}, { "none:inserted" }, {} },
  { "train", false, "reachable", {}, { "none:inserted" }, {} },
  { "turnin", false, "reachable", {}, { "none:inserted" }, {} },
}

describe("Flight automation: only the guide's own .fly", function()
  for _, case in ipairs(CASES) do
    it(string.format("%s step, .fly %s, node %s", case[1], case[2] and "present" or "absent", case[3]), function()
      route()
      if case[2] then table.insert(ns.GeneratedRoute.guides[1].steps[2].elements, { kind = "fly", location = "Thunder Bluff" }) end
      local stop = KINDS[case[1]]
      Route.Prioritize = function(_, current)
        if stop then
          local copy = {}
          for k, v in pairs(stop) do copy[k] = v end
          copy.guards, copy.warnings = {}, {}
          current.guided, current.inserted, current.value = current.value, true, copy
        end
        return current
      end
      -- A planned travel leg is never flown either.
      Route.plan = { kind = "flight", to = "Thunder Bluff, Mulgore" }
      did, notes, game = {}, {}, { nodes = NODES[case[3]] }
      TauracleJournal = nil
      ns.Journal:Init()
      E:Dispatch("TAXIMAP_OPENED")
      expect({ did, flies(), notes }).to_equal({ case[4], case[5], case[6] })
    end)
  end

  it("skips the guide's flight while Ctrl is held, journalling nothing, and takes it once Ctrl is let go", function()
    route()
    table.insert(ns.GeneratedRoute.guides[1].steps[2].elements, { kind = "fly", location = "Thunder Bluff" })
    Route.Prioritize = function(_, current) return current end
    did, notes, game = {}, {}, { nodes = NODES.reachable, ctrl = true }
    TauracleJournal = nil
    ns.Journal:Init()
    E:Dispatch("TAXIMAP_OPENED")
    expect({ did, flies() }).to_equal({ {}, {} })
    game.ctrl = false
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({ "fly:3" })
    Route.Prioritize, Route.FlightNote = prioritize, note
  end)
end)
