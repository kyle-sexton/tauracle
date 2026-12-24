-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua

local ns = __addon_ns
local api = ns.ClientApi
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
api.Now = function() return 100 end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local N = ns.Notices
local heard = 0
N:OnChange(function() heard = heard + 1 end)

describe("Notices", function()
  it(
    "keep a notice for the window and count it unread, with no chat line while chat notices are off (the default)",
    function()
      N:Say("Tauracle: next talent point: Ferocity 2 (Feral Combat)")
      expect(#printed).to_equal(0)
      expect(N:Unread()).to_equal(1)
      expect(N:Recent()[1]).to_equal({ time = 100, text = "Tauracle: next talent point: Ferocity 2 (Feral Combat)" })
      expect(heard).to_equal(1)
    end
  )

  it("print in chat too once the Chat notices switch is on", function()
    ns.Settings:Set("chatNotices", true)
    N:Say("Tauracle: take reward 2, [Leather]")
    expect(printed).to_equal({ "Tauracle: take reward 2, [Leather]" })
    expect(N:Recent()[1].text).to_equal("Tauracle: take reward 2, [Leather]")
    expect(N:Unread()).to_equal(2)
    ns.Settings:Set("chatNotices", false)
  end)

  it("clear the unread count when read, and tell the listeners once", function()
    local before = heard
    N:MarkRead()
    N:MarkRead()
    expect(N:Unread()).to_equal(0)
    expect(heard).to_equal(before + 1)
  end)

  it("keep the newest 20", function()
    for i = 1, 25 do
      N:Say("n" .. i)
    end
    expect(#N:Recent()).to_equal(20)
    expect(N:Recent()[1].text).to_equal("n25")
    expect(N:Recent()[20].text).to_equal("n6")
  end)
end)
