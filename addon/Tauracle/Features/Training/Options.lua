-- The Training slice's options (Kernel/Settings.lua).
local _, ns = ...

ns.Settings:Define({ key = "trainerNotice", group = "Training and Talents", label = "Trainer notice",
  description = "Notes in the Now tab when your class trainer has new spells for you, with their cost (in chat too with Chat notices on).",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "trainerOverlay", group = "Training and Talents", label = "Trainer window summary",
  description = "Shows over the class trainer what is left to train there, its cost and the spells you ignore.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "spellbookTraining", group = "Training and Talents", label = "Spellbook training page",
  description = "Adds a What can I train? page to the game's spellbook, the window's Training list, and a glow on each spell you learned that is on none of your action bars. Where the spellbook has no tabs, a button there opens the window's Training tab instead.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

-- The route reads these two (Features/Route/Service.lua, Port.Priority); key spells are defined in Features/Training/Service.lua.
ns.Settings:Define({ key = "trainingStops", group = "Training and Talents", label = "Training stops",
  description = "The route sends you to your class trainer when a spell your plan needs (a form, or one your macros cast) is due: at once when it has waited more than a level, else when a trainer is a short detour away. Other spells wait for a trainer on your way. Only when you have the money; otherwise the step line says how much you need.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "classQuests", group = "Training and Talents", label = "Class quests first",
  description = "The route puts a class quest that teaches a form or a spell your plan needs ahead of other quests as soon as you can take it, when it is near your route or your hearthstone or a known flight reaches it. Class quests for other spells come in only when they are near your route. Skipped when the guide already has the quest further on.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

-- Spells differ by class, so the list belongs to the character. The menu offers only the spells due now or in
-- the next two levels, and those already ignored.
ns.Settings:Define({ key = "training.ignored", kind = "set", group = "Training and Talents", label = "Ignored trainer spells",
  description = "Ticked spells, every rank, leave the trainer notice, /taur train and the trainer summary.",
  default = {}, perCharacter = true, recommended = { fast = {}, safe = {}, complete = {} },
  choices = function()
    local training = ns.Facade.Training
    return training and ns.Sources and training:IgnoreChoices() or {}
  end })

ns.Boot:Step("Features\\Training\\Options.lua")
