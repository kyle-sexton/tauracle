-- The Automation slice's options (Kernel/Settings.lua). Each stays off while another addon does the
-- same job (Features/Automation/Service.lua), and its status line names that addon.
local _, ns = ...

ns.Settings:Define({ key = "questAutomation", group = "Automation", label = "Accept and hand in quests (hold Ctrl to skip)",
  description = "Accepts offered quests, hands in finished ones and takes the reward when there is no choice.",
  default = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "sellJunk", group = "Automation", label = "Sell junk at merchants",
  description = "Sells your poor-quality items when you open a merchant.",
  default = false, recommended = { fast = true, safe = true, complete = true } })

ns.Boot:Step("Features\\Automation\\Options.lua")
