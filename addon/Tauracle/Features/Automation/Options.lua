local _, ns = ...

local ROUTE = { fast = true, safe = true, complete = false }

ns.Settings:Define({
  key = "questAutomation",
  group = "Automation",
  label = "Accept and hand in quests (hold Ctrl to skip)",
  description = "Accepts the route's quests (every quest in Complete everything), never escorts; hands in finished ones and takes a reward when there is no choice.",
  default = true,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "routeFlight",
  group = "Automation",
  label = "Take the route's flight (hold Ctrl to skip)",
  description = "Flies only where the guide itself says to fly. For a flight Tauracle plans, click the stop the step frame names.",
  default = true,
  recommended = ROUTE,
})

ns.Settings:Define({
  key = "routeHearth",
  group = "Automation",
  label = "Set your hearth where the route says (hold Ctrl to skip)",
  description = "At an innkeeper on a route step that sets your hearth, picks the inn and confirms it.",
  default = true,
  recommended = ROUTE,
})

ns.Settings:Define({
  key = "routeGossip",
  group = "Automation",
  label = "Pick the route's gossip options (hold Ctrl to skip)",
  description = "In a conversation, picks the option the route step names and skips the chat lines it skips.",
  default = true,
  recommended = ROUTE,
})

ns.Settings:Define({
  key = "sellJunk",
  group = "Automation",
  label = "Sell junk at merchants (hold Ctrl to skip)",
  description = "Sells your poor-quality items when you open a merchant.",
  default = false,
  recommended = { fast = true, safe = true, complete = true },
})

ns.Settings:Define({
  key = "questItemButton",
  group = "Automation",
  label = "Quest item bar",
  description = "A row of buttons right of the step frame (drag to move) for the usable quest items in your bags, for you to click: the route step's item or hearthstone first, then items for the quests nearest you, then items that start a quest. Items the game's quest tracker already shows are left out. Hover one to see its quest and what to do; right-click hides it. Hidden when there are none; changes only out of combat. The Now tab turns it off and on too.",
  default = true,
  recommended = ROUTE,
})

ns.Settings:Define({
  key = "questItemBarTracked",
  group = "Automation",
  label = "Also show items the quest tracker shows",
  description = "Puts a quest's own item on the quest item bar even when the game's quest tracker (right side) shows a button for it.",
  default = false,
  recommended = { fast = false, safe = false, complete = false },
})

local SIZES = {}
for n = 1, 6 do
  SIZES[n] = { value = tostring(n), label = n == 1 and "1 button" or (n .. " buttons") }
end

ns.Settings:Define({
  key = "questItemBarSize",
  kind = "choice",
  group = "Automation",
  label = "Quest item bar buttons",
  description = "How many buttons the quest item bar shows at most; the Now tab names the items that do not fit.",
  default = "4",
  recommended = { fast = "4", safe = "4", complete = "4" },
  choices = function() return SIZES end,
})

ns.Settings:Define({
  key = "questItemBar.hidden",
  kind = "set",
  group = "Automation",
  label = "Hidden quest items",
  description = "Items you right-clicked off the quest item bar; uncheck one to show it there again.",
  default = {},
  recommended = { fast = {}, safe = {}, complete = {} },
  choices = function()
    local out = {}
    for key in pairs(ns.Settings:Get("questItemBar.hidden") or {}) do
      out[key] = ns.ClientApi.ItemName("item:" .. key) or ("Item " .. key)
    end
    return out
  end,
})

ns.Settings:Define({
  key = "targetMacro",
  group = "Automation",
  label = "TAUR_Target macro",
  description = "Keeps a character macro, TAUR_Target, that targets the route step's NPCs and mobs when you press it; rewritten only out of combat.",
  default = true,
  recommended = ROUTE,
})

ns.Boot:Step("Features\\Automation\\Options.lua")
