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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Adapters/Settings/AceDB.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: tests/lua/support/Globals.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local printed, slash = {}, {}
api.Now = function() return 5 end
api.InCombat = function() return false end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
api.PlayerLevel = function() return 12 end
api.PlayerMapId = function() return 1438 end
api.Print = function(text) printed[#printed + 1] = text end
api.RegisterSlash = function(command, handler) slash[command] = handler end
local errors = 0
api.ErrorCount = function() return errors end
local registered = {}
api.CreateFrame = function()
  return { RegisterEvent = function(_, e) registered[e] = true end, SetScript = function() end }
end
ns.SourceAdapters = {
  Fake = {
    id = "Fake",
    trust = "verified",
    probe = function() return true, "ok" end,
    provides = { QuestSource = { QuestsOn = function() return { { id = 2 } } end } },
  },
}

local aceCalls = {}
local aceDB = {
  New = function(_, name, defaults, defaultProfile)
    aceCalls[#aceCalls + 1] = { name = name, defaults = defaults, defaultProfile = defaultProfile }
    local stored = ns.TestGlobals[name] or { global = {}, char = { ["Turok - PvE"] = {} } }
    ns.TestGlobals[name] = stored
    return { global = stored.global, char = stored.char["Turok - PvE"] }
  end,
}
local withAceDB = false
api.Library = function(name) return withAceDB and name == "AceDB-3.0" and aceDB or nil end
TauracleCharacter = { features = { questPins = false } }
TauracleData = { loadMs = 8.26, zones = {} }
api.AddOnMemoryKB = function(name) return name == "Tauracle_Data" and 61.6 or nil end

local chunk = __deferred["addon/Tauracle/Core/Bootstrap.lua"]

describe("Bootstrap", function()
  it("registers the game events and the /taur command", function()
    chunk("Tauracle", ns)
    expect(registered.ADDON_LOADED).to_equal(true)
    expect(registered.PLAYER_ENTERING_WORLD).to_equal(true)
    expect(type(slash["/taur"])).to_equal("function")
  end)

  it("opens the Journal and probes sources for this addon only, before any slice's login handler", function()
    TauracleJournal = nil
    ns.Events:Dispatch("ADDON_LOADED", "SomeOtherAddon")
    expect(TauracleJournal).to_be_nil()
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleJournal.version).to_equal(1)
    expect(ns.Sources:Status("Fake")).to_equal("up")
  end)

  it("records Tauracle_Data's memory and load time in the boot trace once the addon loads", function()
    local steps = table.concat(ns.Boot.steps, ",")
    expect(string.find(steps, "addon-loaded,Tauracle_Data kb=62 ms=8.3", 1, true) ~= nil).to_equal(true)
  end)

  it("binds an in-memory settings store when AceDB-3.0 is missing, and moves the old switches into it once", function()
    expect(ns.Settings:Get("questPins")).to_equal(false)
    expect(TauracleCharacter.settingsMigrated).to_equal(2)
    expect(TauracleCharacter.features).to_equal({ questPins = false })
    local steps = table.concat(ns.Boot.steps, ",")
    expect(string.find(steps, "missing:AceDB-3.0", 1, true) ~= nil).to_equal(true)
    local migrated
    for _, e in ipairs(TauracleJournal.entries) do
      if e.kind == "settings-migrated" then migrated = e end
    end
    expect(migrated.kind).to_equal("settings-migrated")
    expect(migrated.data).to_equal({ moved = 1 })
  end)

  it("binds AceDB-3.0 over TauracleAccountSettings, with no defaults for AceDB to strip, when it loaded", function()
    withAceDB = true
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    local before = #TauracleJournal.entries
    expect(aceCalls).to_equal({ { name = "TauracleAccountSettings" } })
    expect(ns.Settings:Get("questPins")).to_equal(true)
    ns.Settings:Set("questPins", false)
    expect(TauracleAccountSettings.global.questPins).to_equal(false)
    ns.Settings:Set("questPins", true, "character")
    expect(TauracleAccountSettings.char["Turok - PvE"].questPins).to_equal(true)
    expect(#TauracleJournal.entries).to_equal(before + 2)
  end)

  it("records the load with the Lua error count once the player is in the world", function()
    errors = 2
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data).to_equal({
      class = "DRUID",
      level = 12,
      sources = 1,
      errors = 2,
      wizardDone = false,
      mode = "fast",
      safe = false,
    })
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect(TauracleJournal.entries[#TauracleJournal.entries]).to_equal(last)
  end)

  it("records when the plan was refreshed in the load entry as plan=", function()
    ns.GeneratedPlan = { plans = {}, defaults = {}, refreshedAt = "2026-11-19T12:00:00.000Z" }
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data.plan).to_equal("2026-11-19T12:00:00.000Z")
    ns.GeneratedPlan = nil
  end)

  local shown
  ns.Facade.Window = {
    Toggle = function() shown[#shown + 1] = "toggle" end,
    Open = function(_, tab) shown[#shown + 1] = "open " .. tostring(tab) end,
    Report = function(_, tab, title, lines) shown[#shown + 1] = { tab = tab, title = title, lines = lines } end,
  }

  it(
    "toggles the window on a bare /taur, and opens the tab a command or a tab's name names, printing nothing",
    function()
      shown, printed = {}, {}
      slash["/taur"]("")
      slash["/taur"]("options")
      slash["/taur"]("status")
      slash["/taur"]("Gathering")
      slash["/taur"]("talents")
      expect(shown).to_equal({ "toggle", "open settings", "open tools", "open gathering", "open training" })
      expect(#printed).to_equal(0)
    end
  )

  it("answers an unknown command with the command list in the Tools tab", function()
    shown = {}
    slash["/taur"]("frobnicate")
    expect(shown[1].tab).to_equal("tools")
    expect(string.find(shown[1].lines[2], "check gear", 1, true) ~= nil).to_equal(true)
  end)

  it("saves the quest rows for a map with /taur dump quests, and says so in the Tools tab", function()
    shown = {}
    slash["/taur"]("dump quests 1438")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("dump-quests")
    expect(last.data.rows).to_equal({ { id = 2 } })
    expect(shown[1]).to_equal({
      tab = "tools",
      title = "Dump",
      lines = { "Saved 1 quests for map 1438. /reload to write them to disk." },
    })
  end)

  it("starts the all-maps dump with /taur dump quests all", function()
    local started = 0
    ns.QuestDump = { Start = function() started = started + 1 end }
    slash["/taur"]("dump quests all")
    expect(started).to_equal(1)
  end)

  it("previews the route at a level with /taur route preview <level>", function()
    local asked
    local step = { id = "10-17 The Barrens#1", variant = "aggregate" }
    ns.Facade.Route = {
      Preview = function(_, level)
        asked = level
        return { { step = step, position = 1 } }
      end,
      View = function() return { text = "Accept - Raptor Hunt" } end,
    }
    ns.RouteLine = { Text = function(view) return "Route: " .. view.text end }
    shown = {}
    slash["/taur"]("route preview 30")
    expect(asked).to_equal(30)
    expect(shown[1]).to_equal({
      tab = "now",
      title = "Route preview at level 30",
      lines = { "1. 10-17 The Barrens#1 (aggregate)", "Route: Accept - Raptor Hunt" },
    })
  end)
end)
