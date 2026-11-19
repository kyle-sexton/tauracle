-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local printed, slash = {}, {}
api.Now = function() return 5 end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
api.PlayerLevel = function() return 12 end
api.PlayerMapId = function() return 1438 end
api.Print = function(text) printed[#printed + 1] = text end
api.RegisterSlash = function(key, command, handler) slash[command] = handler end
errors = 0
api.ErrorCount = function() return errors end
local registered = {}
api.CreateFrame = function()
  return { RegisterEvent = function(_, e) registered[e] = true end, SetScript = function() end }
end
ns.SourceAdapters = { Fake = { id = "Fake", trust = "verified", probe = function() return true, "ok" end,
  provides = { QuestSource = { QuestsOn = function() return { { id = 2 } } end } } } }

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

  it("records the load with the Lua error count once the player is in the world", function()
    errors = 2
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data).to_equal({ class = "DRUID", level = 12, sources = 1, errors = 2 })
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect(TauracleJournal.entries[#TauracleJournal.entries]).to_equal(last)
  end)

  it("saves the quest rows for a map with /taur dump quests", function()
    slash["/taur"]("dump quests 1438")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("dump-quests")
    expect(last.data.rows).to_equal({ { id = 2 } })
  end)
end)
