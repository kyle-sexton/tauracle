local _, ns = ...

ns.Settings:Define({
  key = "talentPlan",
  group = "Training and Talents",
  label = "Talent plan",
  description = "Shows the next talent points the plan spends, beside the talent window.",
  default = true,
  perCharacter = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "talentSpend",
  kind = "choice",
  group = "Training and Talents",
  label = "Spend talent points (hold Ctrl to skip)",
  description = "One click: a Spend button beside the talent window and in the Training tab spends the plan's next points. Automatic: spends each new point the plan names as soon as you have it, out of combat. Stops, and says why, when the plan's next talent cannot be learned yet.",
  default = "click",
  perCharacter = true,
  recommended = { fast = "click", safe = "click", complete = "click" },
  choices = function()
    return {
      { value = "click", label = "One click" },
      { value = "auto", label = "Automatic" },
      { value = "off", label = "Off" },
    }
  end,
})

ns.Boot:Step("Features\\Talents\\Options.lua")
