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

ns.Boot:Step("Features\\CombatSetup\\Options.lua")
