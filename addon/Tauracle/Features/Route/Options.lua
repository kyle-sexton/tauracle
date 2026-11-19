-- The Route slice's options (Kernel/Settings.lua). The complete goal turns the route off.
local _, ns = ...

ns.Settings:Define({ key = "routeLine", group = "Route", label = "Route line",
  description = "Shows the next step of the leveling route in a line on screen.",
  default = true, recommended = { fast = true, safe = true, complete = false } })

ns.Settings:Define({ key = "routeArrow", group = "Route", label = "Route arrow",
  description = "Points an arrow at the place the next route step happens.",
  default = true, recommended = { fast = true, safe = true, complete = false } })

ns.Boot:Step("Features\\Route\\Options.lua")
