-- Townsfolk pins on the zone map, as Questie's QuestieMenu/Townsfolk.lua finds them: flight masters and innkeepers by
-- their NPC flags, and the vendors of food and drink for the player's level (Questie's food and drink lists, an item
-- counting while its required level is within 20 below the player's), each only when friendly to the player's faction.
local _, ns = ...

local api = ns.ClientApi

local KINDS = {
  { flag = "FLIGHT_MASTER", label = "Flight master", icon = "Interface\\Minimap\\Tracking\\FlightMaster" },
  { flag = "INNKEEPER", label = "Innkeeper", icon = "Interface\\Minimap\\Tracking\\Innkeeper" },
}
local FOOD_ICON = "Interface\\Minimap\\Tracking\\Food"
local LETTER = { Horde = "H", Alliance = "A" }

local Townsfolk = {}

local function friendly(npc, faction)
  return npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction]
end

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value, answer and answer.provenance
end

--- The NPC ids selling an item of `list` the player can use at `level`: required level within 20 below it.
function Townsfolk.SupplyVendors(list, level)
  local out = {}
  for _, itemId in ipairs(list or {}) do
    local item = ask("ItemVendors", itemId)
    local required = item and item.requiredLevel
    if item and (not required or (required <= level and required >= level - 20)) then
      for _, npcId in ipairs(item.vendors) do out[npcId] = true end
    end
  end
  return out
end

-- Flight masters and innkeepers by kind, read once: the NPC table is long.
local byKind
local function people()
  if byKind then return byKind end
  local flags = ask("NpcFlags")
  if not flags then return {} end
  local masks = {}
  for _, kind in ipairs(KINDS) do masks[kind.flag] = flags[kind.flag] end
  byKind = ask("NpcsWithFlags", masks) or {}
  return byKind
end

function Townsfolk:PinsFor(uiMapId)
  local pins, faction = {}, api.PlayerFaction()
  local _, provenance = ask("NpcFlags")
  if not provenance then return pins end
  local function add(npc, label, icon)
    if not friendly(npc, faction) then return end
    for _, p in ipairs(npc.points or {}) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = { key = string.format("townsfolk:%d:%d:%.3f:%.3f", npc.id, uiMapId, p.x, p.y), point = p, label = "",
          title = npc.name, icon = icon, world = true, lines = { { npc.name }, { label, 1, 1, 1 } }, provenance = provenance }
      end
    end
  end
  for _, kind in ipairs(KINDS) do
    for _, npc in ipairs(people()[kind.flag] or {}) do add(npc, kind.label, kind.icon) end
  end
  local supplies = ns.QuestiePolicy and ns.QuestiePolicy.supplies or {}
  local level = api.PlayerLevel() or 1
  local vendors = Townsfolk.SupplyVendors(supplies.food, level)
  for npcId in pairs(Townsfolk.SupplyVendors(supplies.drink, level)) do vendors[npcId] = true end
  for npcId in pairs(vendors) do
    local npc = ask("Npc", npcId)
    if npc then add(npc, "Food and drink for your level", FOOD_ICON) end
  end
  return pins
end

function Townsfolk:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  local pins = ns.Features:IsOn("townsfolkPins") and self:PinsFor(uiMapId) or {}
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("townsfolk", pins)
    ns.Journal:Append("townsfolk-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count })
  end)
end

local refresh = api.Protect("townsfolk pins", function() Townsfolk:Refresh() end)
for _, event in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" }) do ns.Events:On(event, refresh) end
-- The first read walks every NPC; it waits until the login burst has passed.
ns.Events:On("PLAYER_ENTERING_WORLD", function() api.After(5, refresh) end)
ns.Features:OnChange("townsfolkPins", refresh)

ns.Townsfolk = Townsfolk
ns.Boot:Step("Features\\Quests\\Townsfolk.lua")
