-- The Training slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "trainerNotice", group = "Training and Talents", label = "Trainer notice",
  description = "Says in chat when your class trainer has new spells for you.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Training\\Options.lua")
