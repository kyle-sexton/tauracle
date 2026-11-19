-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Settings/Service.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.Clock = function() return "20:31:05" end
api.InCombat = function() return false end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())

-- LoggingChat as the game documents it: LoggingChat(on) switches the log, LoggingChat() answers whether it is on.
local logging, calls = false, 0
LoggingChat = function(on)
  if on ~= nil then
    calls = calls + 1
    logging = on
  end
  return logging
end

local function last() return TauracleJournal.entries[#TauracleJournal.entries] end

describe("Write the game's chat log", function()
  it("turns the game's chat log on at login, journals it, and prints no probe while chat notices are off", function()
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(logging).to_equal(true)
    expect(last().kind).to_equal("chat-log")
    expect(last().data).to_equal({ on = true })
    expect(#printed).to_equal(0)
  end)

  it("prints one probe line when the log is on and chat notices are on, and leaves an already-on log alone", function()
    ns.Settings:Set("chatNotices", true)
    calls = 0
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(printed).to_equal({ "Tauracle: chat log probe 20:31:05" })
    expect(calls).to_equal(0)
  end)

  it("leaves the chat log as the player set it when switched off", function()
    ns.Settings:Set("chatLog", false)
    logging, printed = false, {}
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(logging).to_equal(false)
    expect(#printed).to_equal(0)
  end)

  it("journals the log as off on a client without LoggingChat", function()
    LoggingChat = nil
    ns.Settings:Set("chatLog", true)
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(last().data).to_equal({ on = false })
    expect(#printed).to_equal(0)
  end)
end)
