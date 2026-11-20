-- The Quests slice's options (Kernel/Settings.lua).
local _, ns = ...

local ALL = { fast = true, safe = true, complete = true }

ns.Settings:Define({ key = "questPins", group = "Questing", label = "Quest pins on the map",
  description = "Marks where to pick up the quests you can take, with the experience each gives.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "questObjectives", group = "Questing", label = "Objective areas on the map",
  description = "Marks where the mobs, objects and drops for the quests of your current and next route steps are, until each objective is done.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "questXp", group = "Questing", label = "Quest experience on pins",
  description = "Shows on quest pins and the route line the experience a quest gives at your level.",
  default = true, recommended = ALL })

-- Questie's defaults: grey and repeatable quests hidden, group quests shown; a fast or safe run skips them all.
ns.Settings:Define({ key = "questTrivial", group = "Questing", label = "Grey quests",
  description = "Also marks quests so far below your level that they give little experience.",
  default = false, recommended = { fast = false, safe = false, complete = true } })

ns.Settings:Define({ key = "questRepeatable", group = "Questing", label = "Repeatable quests",
  description = "Also marks daily, weekly and other repeatable quests.",
  default = false, recommended = { fast = false, safe = false, complete = true } })

ns.Settings:Define({ key = "questGroup", group = "Questing", label = "Group, dungeon and raid quests",
  description = "Also marks elite group quests and quests for dungeons and raids.",
  default = true, recommended = { fast = false, safe = false, complete = true } })

ns.Settings:Define({ key = "questTooltips", group = "Questing", label = "Quest lines on mob tooltips",
  description = "Adds to a mob's tooltip the quests it is needed for, your progress and its drop chance.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "questNameplates", group = "Questing", label = "Quest icon on nameplates",
  description = "Puts a small quest icon over the nameplates of mobs a quest in your log needs.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "breadcrumbWarning", group = "Questing", label = "Lost breadcrumb warning",
  description = "Notes once in the Now tab when you take a quest whose breadcrumb you have not done, so its experience is lost (in chat too with Chat notices on).",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "townsfolkPins", group = "Questing", label = "Flight masters, innkeepers and food on the map",
  description = "Marks flight masters, innkeepers and the vendors of food and drink for your level on the zone map.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "questObjectivesAll", group = "Questing", label = "Objective areas for every quest in your log",
  description = "Marks the objective areas of every quest in your log, not only the route's. Without a route (Complete everything) every quest is marked anyway.",
  default = false, recommended = { fast = false, safe = false, complete = true } })

ns.Settings:Define({ key = "shareSpots", group = "Questing", label = "Share learned spots",
  description = "Sends where you finish objectives to your group and guild, and takes theirs; a shared spot is used once two players agree on it and you have none of your own.",
  default = true, recommended = ALL })

-- Approved automation (owner, 2026-11-19, "One click"): abandoning the quests the triage finds not worth finishing,
-- on the Quests tab's button and one confirm, out of combat, never while Ctrl is held.
ns.Settings:Define({ key = "questAbandon", group = "Questing", label = "Offer to abandon quests not worth finishing (hold Ctrl to skip)",
  description = "The Quests tab lists the quests not worth finishing (grey, off the route, no chain worth it) with an Abandon these button; one confirm abandons exactly those, out of combat.",
  default = true, recommended = { fast = true, safe = true, complete = false } })

ns.Boot:Step("Features\\Quests\\Options.lua")
