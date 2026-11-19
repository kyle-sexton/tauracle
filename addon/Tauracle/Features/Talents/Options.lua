-- The Talents slice's options (Kernel/Settings.lua). Per character: the plan follows this character's saved spec
-- (Kernel/Plan.lua).
local _, ns = ...

ns.Settings:Define({ key = "talentPlan", group = "Training and Talents", label = "Talent plan",
  description = "Shows the next talent points the plan spends, beside the talent window.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Talents\\Options.lua")
