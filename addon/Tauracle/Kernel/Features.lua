local _, ns = ...

local Features = { listeners = {} }

function Features:IsOn(name) return ns.Settings:Get(name) == true end

function Features:OnChange(name, fn)
  local list = self.listeners[name]
  if not list then
    list = {}
    self.listeners[name] = list
  end
  list[#list + 1] = fn
  ns.Settings:OnChange(name, fn)
end

function Features:Set(name, on) ns.Settings:Set(name, on == true) end

function Features:Changed()
  ns.CombatQueue:Run(function()
    for _, o in ipairs(ns.Settings:Options()) do
      for _, fn in ipairs(Features.listeners[o.key] or {}) do
        fn()
      end
    end
  end)
end

ns.Features = Features
ns.Boot:Step("Kernel\\Features.lua")
