-- The Talents slice's options (Kernel/Settings.lua). Per character: the plan follows this character's saved spec
-- (Kernel/Plan.lua).
local _, ns = ...

ns.Settings:Define({ key = "talentPlan", group = "Training and Talents", label = "Talent plan",
  description = "Shows the next talent points the plan spends, beside the talent window.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

-- Approved automation (owner, 2026-11-19): spending the plan's points. One click shows a button; Automatic spends
-- each new point. Either way only the points the plan names, out of combat, and never while Ctrl is held.
ns.Settings:Define({ key = "talentSpend", kind = "choice", group = "Training and Talents", label = "Spend talent points (hold Ctrl to skip)",
  description = "One click: a Spend button beside the talent window and in the Training tab spends the plan's next points. Automatic: spends each new point the plan names as soon as you have it, out of combat. Stops, and says why, when the plan's next talent cannot be learned yet.",
  default = "click", perCharacter = true, recommended = { fast = "click", safe = "click", complete = "click" },
  choices = function()
    return { { value = "click", label = "One click" }, { value = "auto", label = "Automatic" }, { value = "off", label = "Off" } }
  end })

ns.Boot:Step("Features\\Talents\\Options.lua")
