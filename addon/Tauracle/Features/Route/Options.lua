local _, ns = ...

ns.Settings:Define({
  key = "routeLine",
  group = "Route",
  label = "Step frame",
  description = "Shows the route's current step, its progress and any warning in a box you can drag; hover it for the next steps. The route goes on from the last guide step it showed, also after you log out.",
  default = true,
  recommended = { fast = true, safe = true, complete = false },
})

ns.Settings:Define({
  key = "routeArrow",
  group = "Route",
  label = "Route arrow",
  description = "Points an arrow at the place the next route step happens.",
  default = true,
  recommended = { fast = true, safe = true, complete = false },
})

ns.Settings:Define({
  key = "stepFrameLocked",
  group = "Route",
  label = "Lock the step frame",
  description = "Keeps the step frame where it is: dragging it no longer moves it.",
  default = false,
  recommended = { fast = false, safe = false, complete = false },
})

ns.Settings:Define({
  key = "stepFrameCombatHide",
  group = "Route",
  label = "Hide the step frame in combat",
  description = "Hides the step frame and its arrow while you are in combat.",
  default = false,
  recommended = { fast = false, safe = false, complete = false },
})

ns.Settings:Define({
  key = "deathArrow",
  group = "Route",
  label = "Corpse arrow",
  description = "When you are a ghost, points the arrow at your corpse, or at the nearest spirit healer on a step that asks you to die.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "routePins",
  group = "Route",
  label = "Route step on the map",
  description = "Marks the places of the current route step on the world map and minimap, and draws the guide's paths on the world map.",
  default = true,
  recommended = { fast = true, safe = true, complete = false },
})

ns.Settings:Define({
  key = "flightTimers",
  group = "Route",
  label = "Flight timers",
  description = "Shows how long a flight takes on the flight master's map, and the time left while you fly.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "levelingTracker",
  group = "Route",
  label = "Leveling tracker",
  description = "Records the time, deaths and experience by source of each level, shown in the Now tab.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "routeTurnIns",
  group = "Route",
  label = "Quest stops on the way",
  description = "Adds a stop, a step ahead of the route's next one, when a short detour lets you hand in a finished quest (unless the route turns it in later) or finish an objective of a quest in your log that is worth the time.",
  default = true,
  recommended = { fast = true, safe = true, complete = false },
})

ns.Settings:Define({
  key = "routeGroupQuests",
  group = "Route",
  label = "Group quests on the route",
  description = "Keeps the guide's group and elite quest steps on the route; off, the route takes the solo steps instead, as RestedXP does by default.",
  default = false,
  recommended = { fast = false, safe = false, complete = false },
})

ns.Settings:Define({
  key = "routeFlightPaths",
  group = "Route",
  label = "Get flight paths on the way",
  description = "Puts a step to learn a flight path your character lacks ahead of the route when its flight master is a short detour away, unless the route gets it in the next few steps.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "routeGrindFill",
  group = "Route",
  label = "Fill grind steps with quests",
  description = "When the route asks you to grind experience, the step frame shows the nearby quest that gives the most experience a minute instead, as long as one beats grinding; hovering the step frame lists the others and the grind target.",
  default = true,
  recommended = { fast = true, safe = true, complete = false },
})

ns.Boot:Step("Features\\Route\\Options.lua")
