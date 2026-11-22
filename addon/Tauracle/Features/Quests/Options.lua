-- The Quests slice's options (Kernel/Settings.lua).
local _, ns = ...

local ALL = { fast = true, safe = true, complete = true }

ns.Settings:Define({ key = "questPins", group = "Questing", label = "Quest pins on the map",
  description = "Marks where to pick up the quests you can take, with the experience each gives.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "questObjectives", group = "Questing", label = "Objective areas on the map",
  description = "Marks where the mobs, objects and drops for the quests in your log are, until each objective is done.",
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

-- Towns and services (Townsfolk.lua): one switch per kind, then where they show.
local MAP = "Map: towns and services"
local NONE = { fast = false, safe = false, complete = false }
for _, s in ipairs({
  { "mapMailbox", "Mailboxes", "Marks mailboxes on the map.", true },
  { "mapInnkeeper", "Innkeepers", "Marks innkeepers of your faction on the map.", true },
  { "mapFlightMaster", "Flight masters", "Marks flight masters of your faction on the map.", true },
  { "mapRepair", "Repair", "Marks the vendors of your faction who repair gear on the map.", true },
  { "mapFood", "Food and drink", "Marks the vendors of your faction selling food and drink for your level on the map.", true },
  { "mapGoods", "General goods and reagents", "Marks general goods and reagent vendors of your faction on the map.", false },
  { "mapClassTrainer", "Class trainers", "Marks the trainers of your class and faction on the map.", true },
  { "mapProfessionTrainer", "Profession trainers", "Marks the trainers of your professions, and of First Aid, Cooking and Fishing, of your faction on the map.", false },
  { "mapBanker", "Bankers", "Marks the bankers of your faction on the map.", false },
  { "mapAuctioneer", "Auction house", "Marks the auctioneers of your faction on the map.", false },
  { "mapStableMaster", "Stable masters", "Marks the stable masters of your faction on the map, for hunters only.", false },
  { "mapSpiritHealer", "Spirit healers", "Marks spirit healers on the map.", true },
  { "mapBattlemaster", "Battlemasters", "Marks the battlemasters of your faction on the map.", false },
  { "mapServicesWorld", "On the world map", "Shows the towns and services switched on above on the zone's world map.", true },
  { "mapServicesMinimap", "On the minimap", "Shows the towns and services switched on above on the minimap, only those nearby.", true },
}) do
  ns.Settings:Define({ key = s[1], group = MAP, label = s[2], description = s[3], default = s[4], recommended = s[4] and ALL or NONE })
end

ns.Settings:Define({ key = "questObjectivesAll", group = "Questing", label = "Objective areas for every quest in your log",
  description = "Marks the objective areas of every quest in your log, those of quests off your current and next route steps dimmed; off marks the route's only. Without a route (Complete everything) every quest is marked anyway.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "shareSpots", group = "Questing", label = "Share learned spots",
  description = "Sends where you finish objectives to your group and guild, and takes theirs; a shared spot is used once two players agree on it and you have none of your own.",
  default = true, recommended = ALL })

-- Approved automation (owner, 2026-11-19, "One click"): abandoning the quests the triage finds not worth finishing,
-- on the Quests tab's button and one confirm, out of combat, never while Ctrl is held.
ns.Settings:Define({ key = "questAbandon", group = "Questing", label = "Offer to abandon quests not worth finishing (hold Ctrl to skip)",
  description = "The Quests tab lists the quests not worth finishing (grey, off the route, no chain worth it) with an Abandon these button; one confirm abandons exactly those, out of combat.",
  default = true, recommended = { fast = true, safe = true, complete = false } })

ns.Boot:Step("Features\\Quests\\Options.lua")
