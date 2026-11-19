-- Feature switches, saved per character in TauracleCharacter.features (CharacterChoice); every feature is on
-- until switched off. Each slice checks IsOn at its entry and, through OnChange, redraws or clears what it
-- shows when its switch (or the character's choice) changes. Changes apply out of combat.
local _, ns = ...

local Features = {
  list = {
    { name = "questPins", label = "Quest pins on the map" },
    { name = "gearVerdicts", label = "Gear verdicts on item tooltips" },
    { name = "rewardHighlight", label = "Quest reward highlight" },
    { name = "trainerNotice", label = "Trainer notice" },
    { name = "talentPlan", label = "Talent plan" },
    { name = "gatheringPins", label = "Gathering pins" },
    { name = "routeLine", label = "Route line" },
    { name = "routeArrow", label = "Route arrow" },
    { name = "questAutomation", label = "Accept and hand in quests (hold Ctrl to skip)" },
    { name = "gameSettings", label = "Game settings from the plan" },
    { name = "combatSetup", label = "Combat setup: macros, bars and mouse buttons" },
    { name = "lootSettings", label = "Offer the loot settings" },
    { name = "comboHint", label = "Combo points and finisher hint" },
  },
  listeners = {},
}

local known = {}
for _, feature in ipairs(Features.list) do known[feature.name] = true end

function Features:IsOn(name)
  local saved = type(TauracleCharacter) == "table" and TauracleCharacter.features
  return not (type(saved) == "table" and saved[name] == false)
end

--- Calls fn() after the named feature is switched (and after the wizard saves a new choice).
function Features:OnChange(name, fn)
  local list = self.listeners[name]
  if not list then
    list = {}
    self.listeners[name] = list
  end
  list[#list + 1] = fn
end

local function notify(name)
  for _, fn in ipairs(Features.listeners[name] or {}) do fn() end
end

--- Switches a feature on or off and saves it; the slices redraw out of combat.
function Features:Set(name, on)
  if not known[name] then error("Tauracle: unknown feature " .. tostring(name), 2) end
  local c = ns.Plan:Character()
  if type(c.features) ~= "table" then c.features = {} end
  c.features[name] = on == true
  ns.CombatQueue:Run(function() notify(name) end)
end

--- Every slice redraws out of combat (the spec or mode changed).
function Features:Changed()
  ns.CombatQueue:Run(function()
    for _, feature in ipairs(Features.list) do notify(feature.name) end
  end)
end

ns.Features = Features
ns.Boot:Step("Kernel\\Features.lua")
