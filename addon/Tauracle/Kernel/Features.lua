-- Feature switches: the boolean options the slices declare in their Features/<slice>/Options.lua, read and saved
-- through the settings port (Kernel/Settings.lua). Each slice checks IsOn at its entry and, through OnChange,
-- redraws or clears what it shows when its switch (or the character's choice) changes. Changes apply out of combat.
local _, ns = ...

local Features = { listeners = {} }

function Features:IsOn(name) return ns.Settings:Get(name) == true end

--- Calls fn() after the named feature is switched (and after the wizard saves a new choice).
function Features:OnChange(name, fn)
  local list = self.listeners[name]
  if not list then
    list = {}
    self.listeners[name] = list
  end
  list[#list + 1] = fn
  ns.Settings:OnChange(name, fn)
end

--- Switches a feature on or off and saves it; the slices redraw out of combat.
function Features:Set(name, on) ns.Settings:Set(name, on == true) end

--- Every slice redraws out of combat (the spec or mode changed).
function Features:Changed()
  ns.CombatQueue:Run(function()
    for _, o in ipairs(ns.Settings:Options()) do
      for _, fn in ipairs(Features.listeners[o.key] or {}) do fn() end
    end
  end)
end

ns.Features = Features
ns.Boot:Step("Kernel\\Features.lua")
