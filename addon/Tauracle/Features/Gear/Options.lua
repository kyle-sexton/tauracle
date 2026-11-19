-- The Gear slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "gearVerdicts", group = "Gear", label = "Gear verdicts on item tooltips",
  description = "Adds an upgrade or not line to item tooltips, scored for your spec.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "rewardHighlight", group = "Gear", label = "Quest reward highlight",
  description = "Highlights the quest reward that is the best upgrade for you.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Gear\\Options.lua")
