-- The Automation slice's options (Kernel/Settings.lua). Each stays off while another addon does the
-- same job (Features/Automation/Service.lua), and its status line names that addon. The route automations and
-- helpers follow the route, which Complete everything turns off.
local _, ns = ...

local ROUTE = { fast = true, safe = true, complete = false }

ns.Settings:Define({ key = "questAutomation", group = "Automation", label = "Accept and hand in quests (hold Ctrl to skip)",
  description = "Accepts the route's quests (every quest in Complete everything), never escorts; hands in finished ones and takes a reward when there is no choice.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "routeFlight", group = "Automation", label = "Take the route's flight (hold Ctrl to skip)",
  description = "At a flight master, flies to the stop the route step names.",
  default = true, recommended = ROUTE })

ns.Settings:Define({ key = "routeHearth", group = "Automation", label = "Set your hearth where the route says (hold Ctrl to skip)",
  description = "At an innkeeper on a route step that sets your hearth, picks the inn and confirms it.",
  default = true, recommended = ROUTE })

ns.Settings:Define({ key = "routeGossip", group = "Automation", label = "Pick the route's gossip options (hold Ctrl to skip)",
  description = "In a conversation, picks the option the route step names and skips the chat lines it skips.",
  default = true, recommended = ROUTE })

ns.Settings:Define({ key = "sellJunk", group = "Automation", label = "Sell junk at merchants (hold Ctrl to skip)",
  description = "Sells your poor-quality items when you open a merchant.",
  default = false, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "questItemButton", group = "Automation", label = "Quest item button",
  description = "Shows a button for the route step's quest item, or your hearthstone, for you to click; it changes only out of combat.",
  default = true, recommended = ROUTE })

ns.Settings:Define({ key = "targetMacro", group = "Automation", label = "TAUR_Target macro",
  description = "Keeps a character macro, TAUR_Target, that targets the route step's NPCs and mobs when you press it; rewritten only out of combat.",
  default = true, recommended = ROUTE })

ns.Boot:Step("Features\\Automation\\Options.lua")
