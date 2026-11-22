-- The CombatSetup slice's options (Kernel/Settings.lua), with the combo hint it plans (Display/ComboHint.lua).
-- Both combat options are per character: the setup makes per-character macros (ClientApi.CreateMacro) for this
-- character's class and spec, and the hint shows only for a plan that uses combo points.
local _, ns = ...

ns.Settings:Define({ key = "combatSetup", group = "Combat", label = "Combat setup: macros, bars and mouse buttons",
  description = "Offers to create the plan's macros, put them on your bars and bind mouse buttons, after you confirm.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "comboHint", group = "Combat", label = "Combo points and finisher hint",
  description = "Shows your combo points and when the plan says to use a finisher.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "lootSettings", group = "Automation", label = "Offer the loot settings",
  description = "Offers to turn on auto loot and the interact key on mouse and keyboard, after you confirm.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

-- The mouse button each TAUR_ macro is bound to, per character (the side buttons, the middle one, or none); the
-- default is the plan's key (TAUR_Heal side button 4, TAUR_Panic side button 5), else none.
local KEYS = { { value = "none", label = "None" }, { value = "BUTTON3", label = "Middle mouse button" },
  { value = "BUTTON4", label = "Side mouse button 4" }, { value = "BUTTON5", label = "Side mouse button 5" } }

--- Defines the key setting ("macroKey" .. name) of each macro not defined yet, in name order.
function ns.CombatSetupKeys(macros)
  local keyOf, names = {}, {}
  for _, m in ipairs(macros or {}) do
    if keyOf[m.name] == nil and not ns.Settings:Option("macroKey" .. m.name) then
      keyOf[m.name] = m.key or "none"
      names[#names + 1] = m.name
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local default = keyOf[name]
    ns.Settings:Define({ key = "macroKey" .. name, kind = "choice", group = "Combat", label = name .. " mouse button",
      description = "The mouse button that runs " .. name .. " on this character, or None to leave it unbound. Combat setup offers to "
        .. "move the binding when you choose another, after you confirm.",
      default = default, perCharacter = true, recommended = { fast = default, safe = default, complete = default },
      choices = function() return KEYS end, shown = function()
        for _, m in ipairs(ns.Plan:Get().macros or {}) do if m.name == name then return true end end
        return false
      end })
    -- A new choice offers to move the binding (Setup.lua Offer "keys"), after the player confirms.
    ns.Settings:OnChange("macroKey" .. name, function()
      local cs = ns.Facade.CombatSetup
      if cs and cs.Offer then cs:Offer("keys") end
    end)
  end
end

-- Every plan's macros, so each class's (and each spec's) has its setting.
local all = {}
for _, byClass in pairs(ns.GeneratedPlan and ns.GeneratedPlan.plans or {}) do
  for _, plan in pairs(byClass) do
    for _, m in ipairs(plan.macros or {}) do all[#all + 1] = m end
  end
end
ns.CombatSetupKeys(all)

ns.Boot:Step("Features\\CombatSetup\\Options.lua")
