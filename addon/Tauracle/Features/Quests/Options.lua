-- The Quests slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "questPins", group = "Questing", label = "Quest pins on the map",
  description = "Marks where to pick up the quests you can take, with the experience each gives.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Quests\\Options.lua")
