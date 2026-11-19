-- The Survival slice's options (Kernel/Settings.lua), in the Combat group, for the whole account. The safe goal warns
-- earlier.
local _, ns = ...

local ALL = { fast = true, safe = true, complete = true }

ns.Settings:Define({ key = "survivalLowHealth", group = "Combat", label = "Low-health alert",
  description = "Below 20% health, shows an alert and plays a sound naming the potion, bandage or racial you have; once per drop.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "survivalEarlyWarning", group = "Combat", label = "Warn earlier, at 35% health",
  description = "Moves the low-health alert from 20% to 35% health.",
  default = false, recommended = { fast = false, safe = true, complete = false } })

ns.Settings:Define({ key = "survivalDrowning", group = "Combat", label = "Drowning alert",
  description = "Shows an alert and plays a sound when your breath runs low; once each time you go under.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "dangerPins", group = "Combat", label = "Dangerous mobs on the map",
  description = "Marks RestedXP's elites, rares and patrols on your zone's map, only those a threat at your level (unverified on Forever).",
  default = true, recommended = ALL })

ns.Boot:Step("Features\\Survival\\Options.lua")
