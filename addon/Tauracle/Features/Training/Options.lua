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

-- A true or false saved while this was a switch reads as On the way or Off (`was`).
ns.Settings:Define({ key = "classQuests", kind = "choice", group = "Training and Talents", label = "Class quests",
  description = "Right away: the route makes each class quest you can take the next step, wherever it is. On the way: the route takes a class quest when it is near your route (a quest for a form or a spell your plan needs from farther off, or when your hearthstone or a known flight reaches it); one that waits shows as a dim Later line in the step frame and as a pin on the world map. Off: no class quest steps, lines or pins. The route leaves a class quest its guide has further on to the guide.",
  default = "way", recommended = { fast = "way", safe = "way", complete = "way" }, was = { [true] = "way", [false] = "off" },
  choices = function()
    return { { value = "now", label = "Right away" }, { value = "way", label = "On the way" }, { value = "off", label = "Off" } }
  end })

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
