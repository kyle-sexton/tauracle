-- The Gathering slice's options (Kernel/Settings.lua).
local _, ns = ...

local ALL = { fast = true, safe = true, complete = true }

-- Gathering detours slow a fast run, so only the slower goals recommend the pins.
ns.Settings:Define({ key = "gatheringPins", group = "Gathering", label = "Gathering pins",
  description = "Marks herb, ore and chest spots for the professions you have trained.",
  default = true, recommended = { fast = false, safe = true, complete = true } })

ns.Settings:Define({ key = "gatherOre", group = "Gathering", label = "Ore",
  description = "Marks mining nodes, once Mining is trained and your skill reaches the node.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatherHerb", group = "Gathering", label = "Herbs",
  description = "Marks herbs, once Herbalism is trained and your skill reaches the herb.",
  default = true, recommended = ALL })

-- Chests clutter the map for a fast run.
ns.Settings:Define({ key = "gatherContainer", group = "Gathering", label = "Chests",
  description = "Marks chests and other containers anyone can open.",
  default = true, recommended = { fast = false, safe = true, complete = true } })

ns.Settings:Define({ key = "gatherFishing", group = "Gathering", label = "Fishing pools",
  description = "Marks fishing pools, once Fishing is trained.",
  default = true, recommended = { fast = false, safe = false, complete = true } })

ns.Settings:Define({ key = "gatheringMinimap", group = "Gathering", label = "Gathering pins on the minimap",
  description = "Shows the gathering pins within 400 yards on the minimap, until the game's own dot takes over at 70.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatheringWorldMap", group = "Gathering", label = "Gathering pins on the world map",
  description = "Shows the gathering pins on the zone map; never on the continent or world map.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatheringNearRoute", group = "Gathering", label = "Only near my route",
  description = "On the zone map, marks only the nodes within 300 yards of your current and next route steps or of you; chests near the route only.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatheringHideGrey", group = "Gathering", label = "Hide nodes that give no skill-up",
  description = "Leaves off the map the ore and herbs whose skill-up colour at your skill is grey.",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatheringTrackingNotice", group = "Gathering", label = "Tracking is off notice",
  description = "Notes once in the Now tab when you have Mining or Herbalism but no tracking turned on (in chat too with Chat notices on).",
  default = true, recommended = ALL })

ns.Settings:Define({ key = "gatheringLearn", group = "Gathering", label = "Learn nodes you gather",
  description = "Remembers each node you gather that the shipped data lacks, and marks it from then on.",
  default = true, recommended = ALL })

-- The resource names the shipped data knows, for the ignore list.
local function resources()
  local out = {}
  for _, object in pairs(ns.GatherObjects or {}) do out[object.name] = object.label or object.name end
  return out
end

ns.Settings:Define({ key = "gathering.ignored", kind = "set", group = "Gathering", label = "Hidden resources",
  description = "Resources never marked, such as one herb you do not want.",
  default = {}, recommended = { fast = {}, safe = {}, complete = {} }, choices = resources })

ns.Boot:Step("Features\\Gathering\\Options.lua")
