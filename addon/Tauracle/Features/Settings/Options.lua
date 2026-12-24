local _, ns = ...

ns.Settings:Define({
  key = "gameSettings",
  group = "Display",
  label = "Game settings from the plan",
  description = "Sets the game settings the plan recommends, such as enemy nameplates, out of combat.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "mapPinMerge",
  group = "Display",
  label = "One pin per place",
  description = "Draws quest, turn-in, objective and gathering pins at the same spot as one pin whose tooltip lists them all.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})
ns.Features:OnChange("mapPinMerge", function()
  if ns.MapPins then ns.MapPins:Redraw() end
end)

ns.Settings:Define({
  key = "chatNotices",
  group = "Display",
  label = "Chat notices",
  description = "Also prints Tauracle's notices in chat. Off, they show in the Tauracle window's Now tab and light the minimap button.",
  default = false,
  recommended = { fast = false, safe = false, complete = false },
})
ns.Settings:Define({
  key = "chatLog",
  group = "Display",
  label = "Write the game's chat log",
  description = "Turns on the game's chat log (Logs\\WoWChatLog.txt) at login, so the tools outside the game can read play as it happens.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Boot:Step("Features\\Settings\\Options.lua")
