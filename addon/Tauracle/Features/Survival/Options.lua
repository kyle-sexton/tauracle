local _, ns = ...

local ALL = { fast = true, safe = true, complete = true }

ns.Settings:Define({
  key = "survivalLowHealth",
  group = "Combat",
  label = "Low-health alert",
  description = "Below 20% health, shows an alert and plays a sound naming the potion, bandage or racial you have; once per drop.",
  default = true,
  recommended = ALL,
})

ns.Settings:Define({
  key = "survivalEarlyWarning",
  group = "Combat",
  label = "Warn earlier, at 35% health",
  description = "Moves the low-health alert from 20% to 35% health.",
  default = false,
  recommended = { fast = false, safe = true, complete = false },
})

ns.Settings:Define({
  key = "survivalDrowning",
  group = "Combat",
  label = "Drowning alert",
  description = "Shows an alert and plays a sound when your breath runs low; once each time you go under.",
  default = true,
  recommended = ALL,
})

ns.Settings:Define({
  key = "dangerPins",
  group = "Combat",
  label = "Dangerous mobs on the map",
  description = "Marks RestedXP's elites, rares and patrols on your zone's map, only those a threat at your level (unverified on Forever).",
  default = true,
  recommended = ALL,
})

ns.Settings:Define({
  key = "dangerWarning",
  group = "Combat",
  label = "Warn me near dangerous mobs",
  description = "Names on the step frame the nearest elite, rare or patrol within 100 yards of you or your step, only one a threat at your level.",
  default = true,
  recommended = ALL,
})

ns.Settings:Define({
  key = "dangerWarningSound",
  group = "Combat",
  label = "Sound for a dangerous mob near",
  description = "Plays the alert sound when Warn me near dangerous mobs names a mob; once per mob every 5 minutes.",
  default = false,
  recommended = { fast = false, safe = true, complete = false },
})

ns.Settings:Define({
  key = "dangerPackWarning",
  group = "Combat",
  label = "Warn me near a pack of quest mobs",
  description = "Names on the step frame a spot of 4 or more spawns of the mobs your step asks you to kill, within 100 yards of you or your step, and shows it in large text at the top of the screen; once per spot every 5 minutes.",
  default = true,
  recommended = ALL,
})

ns.Settings:Define({
  key = "threatHold",
  group = "Combat",
  label = "Hold kill steps too dangerous solo",
  description = "Leaves a quest's kills for later when the expected pull (the target, mobs close enough to join, their levels and elite or rare rank) is too much for one player at your level; the step frame says why and the level to come back at, and Do it now on the step frame's detail takes it anyway.",
  default = true,
  recommended = ALL,
})

ns.Boot:Step("Features\\Survival\\Options.lua")
