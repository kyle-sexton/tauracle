-- The Talents slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "talentPlan", group = "Training and Talents", label = "Talent plan",
  description = "Shows the next talent points the plan spends, beside the talent window.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Talents\\Options.lua")
