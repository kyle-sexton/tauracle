-- The Gathering slice's options (Kernel/Settings.lua).
local _, ns = ...

-- Gathering detours slow a fast run, so only the slower goals recommend the pins.
ns.Settings:Define({ key = "gatheringPins", group = "Gathering", label = "Gathering pins",
  description = "Marks herb, ore and chest spots for the professions you have trained.",
  default = true, recommended = { fast = false, safe = true, complete = true } })

ns.Boot:Step("Features\\Gathering\\Options.lua")
