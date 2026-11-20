-- The Gear slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "gearVerdicts", group = "Gear", label = "Gear verdicts on item tooltips",
  description = "Adds an upgrade line (+N% vs the item it replaces) to item and loot roll tooltips, scored for your spec.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "rewardHighlight", group = "Gear", label = "Quest reward highlight",
  description = "Marks every quest reward that is an upgrade, or the one that sells for most when none is.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "gearAutoCheck", group = "Gear", label = "Check gear automatically",
  description = "Checks your gear against a merchant, loot, a quest reward or the auction house as it opens, and your bags as they change. Notes only an upgrade in the Now tab (in chat too with Chat notices on).",
  default = true, recommended = { fast = true, safe = true, complete = true } })

-- Off by default: Pawn's scales are the ones Tauracle is checked against (AC25).
ns.Settings:Define({ key = "gearLevelingWeights", group = "Gear", label = "Leveling stat weights",
  description = "Scores gear with RestedXP's weights for your level band instead of Pawn's scales.",
  default = false, recommended = { fast = false, safe = false, complete = false } })

ns.Boot:Step("Features\\Gear\\Options.lua")
