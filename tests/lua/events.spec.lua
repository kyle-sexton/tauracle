-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local KNOWN = { ADDON_LOADED = true, PLAYER_LOGIN = true, PLAYER_LEVEL_UP = true, COMBAT_LOG_EVENT_UNFILTERED = true }
ns.TestGlobals.C_EventUtils = { IsEventValid = function(event) return KNOWN[event] == true end }

local scripts, registered = {}, {}
local frame = {
  RegisterEvent = function(_, event)
    if not KNOWN[event] then error('Attempt to register unknown event "' .. event .. '"') end
    registered[event] = true
  end,
  SetScript = function(_, name, fn) scripts[name] = fn end,
}
ns.ClientApi.CreateFrame = function() return frame end

local function has(list, value)
  for _, v in ipairs(list) do
    if v == value then return true end
  end
  return false
end

describe("Events", function()
  it("wires the known events when a handler names an event this client does not have", function()
    local loaded
    ns.Events:On("ADDON_LOADED", function(name) loaded = name end)
    ns.Events:On("LEARNED_SPELL_IN_TAB", function() end)
    ns.Events:Attach()
    expect(registered.ADDON_LOADED).to_equal(true)
    scripts.OnEvent(frame, "ADDON_LOADED", "Tauracle")
    expect(loaded).to_equal("Tauracle")
    expect(ns.Events.skipped).to_equal({ "LEARNED_SPELL_IN_TAB" })
  end)

  it("skips an unknown event registered after the frame is wired, and registers a known one", function()
    ns.Events:On("NO_SUCH_EVENT", function() end)
    ns.Events:On("PLAYER_LEVEL_UP", function() end)
    expect(registered.PLAYER_LEVEL_UP).to_equal(true)
    expect(ns.Events.skipped).to_equal({ "LEARNED_SPELL_IN_TAB", "NO_SUCH_EVENT" })
  end)

  it("leaves the combat log unregistered on a secret-values client, and registers it on one without", function()
    ns.TestGlobals.issecretvalue = function() return false end
    ns.Events:On("COMBAT_LOG_EVENT_UNFILTERED", function() end)
    expect(registered.COMBAT_LOG_EVENT_UNFILTERED).to_be_nil()
    expect(ns.Events.restricted).to_equal({ "COMBAT_LOG_EVENT_UNFILTERED" })
    expect(has(ns.Boot.steps, "restricted-event:COMBAT_LOG_EVENT_UNFILTERED")).to_equal(true)
    ns.TestGlobals.issecretvalue = nil
    ns.Events.handlers.COMBAT_LOG_EVENT_UNFILTERED = nil
    ns.Events:On("COMBAT_LOG_EVENT_UNFILTERED", function() end)
    expect(registered.COMBAT_LOG_EVENT_UNFILTERED).to_equal(true)
  end)

  it("puts the skipped events and the wiring in the boot trace", function()
    expect(has(ns.Boot.steps, "skipped-event:LEARNED_SPELL_IN_TAB")).to_equal(true)
    expect(has(ns.Boot.steps, "events-wired")).to_equal(true)
    expect(ns.Boot.steps[1]).to_equal("Core\\Boot.lua")
  end)

  it("saves the boot trace on the first frame after loading, even with no event delivered", function()
    TauracleCharacter = { spec = 2, boot = { "an older boot" }, boots = 4 }
    scripts.OnUpdate(frame)
    expect(TauracleCharacter.boot).to_equal(ns.Boot.steps)
    expect(TauracleCharacter.boots).to_equal(5)
    expect(TauracleCharacter.spec).to_equal(2)
    expect(scripts.OnUpdate).to_be_nil()
    ns.Boot:Flush()
    expect(TauracleCharacter.boots).to_equal(5)
  end)
end)
