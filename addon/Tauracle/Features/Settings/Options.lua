-- The Settings slice's options (Kernel/Settings.lua): the game settings the plan sets.
local _, ns = ...

ns.Settings:Define({ key = "gameSettings", group = "Display", label = "Game settings from the plan",
  description = "Sets the game settings the plan recommends, such as enemy nameplates, out of combat.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Settings\\Options.lua")
