-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Display/Window.lua
-- loads: addon/Tauracle/Features/Window/Service.lua

local ns = __addon_ns
local api = ns.ClientApi

-- A frame that is shown when made, as the game's are, and runs its OnHide when a shown frame hides.
local function fake()
  local object = { shown = true, scripts = {} }
  object.Show = function(self) self.shown = true end
  object.Hide = function(self)
    local was = self.shown
    self.shown = false
    if was and self.scripts.OnHide then self.scripts.OnHide(self) end
  end
  object.IsShown = function(self) return self.shown end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.GetStringHeight = function() return 12 end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function() return fake() end
api.Global = function() return fake() end
api.ScreenHeight = function() return 768 end
api.CloseOnEscape = function() end
api.Library = function() return nil end
api.Now = function() return 1 end
api.Clock = function() return "t1" end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local W = ns.Facade.Window

describe("The window, toggled", function()
  it("shows on the first toggle and hides on the next, from the first time it is made", function()
    W:Toggle()
    expect(ns.WindowView.frame.shown).to_equal(true)
    W:Toggle()
    expect(ns.WindowView.frame.shown).to_equal(false)
    W:Toggle()
    expect(ns.WindowView.frame.shown).to_equal(true)
  end)

  it("opens again on the next toggle after Escape or its close button hid it", function()
    ns.WindowView.frame:Hide()
    W:Toggle()
    expect(ns.WindowView.frame.shown).to_equal(true)
  end)
end)
