-- Towns and services on the zone map and the minimap, as Questie's QuestieMenu/Townsfolk.lua finds them: mailboxes
-- (QuestieDB objects named Mailbox), and NPCs by their flags (innkeepers, flight masters, repairers, general goods and
-- reagent vendors, this character's class trainers, the trainers of its professions and of First Aid, Cooking and
-- Fishing, bankers, auctioneers, a hunter's stable masters, spirit healers, battlemasters), plus the vendors of food
-- and drink for the player's level (Questie's food and drink lists, an item counting while its required level is
-- within 20 below the player's). An NPC shows only when friendly to the player's faction or to both. Each kind has its
-- switch in the "Map: towns and services" group (Options.lua), and two more say whether they show on the world map
-- and on the minimap (nearby only: MapPins' minimap rule).
local _, ns = ...

local api = ns.ClientApi

local TRACKING = "Interface\\Minimap\\Tracking\\"
-- In display order. flag: the NPC flag (LibQuestieDB.Enum.npcFlags); object: the object name; legacy: one the old
-- "townsfolkPins" switch covered.
local KINDS = {
  { id = "mailbox", setting = "mapMailbox", label = "Mailbox", icon = TRACKING .. "Mailbox", object = "Mailbox" },
  { id = "innkeeper", setting = "mapInnkeeper", label = "Innkeeper", icon = TRACKING .. "Innkeeper", flag = "INNKEEPER", legacy = true },
  { id = "flightMaster", setting = "mapFlightMaster", label = "Flight master", icon = TRACKING .. "FlightMaster", flag = "FLIGHT_MASTER", legacy = true },
  { id = "repair", setting = "mapRepair", label = "Repair", icon = TRACKING .. "Repair", flag = "REPAIR" },
  { id = "food", setting = "mapFood", label = "Food and drink for your level", icon = TRACKING .. "Food", legacy = true },
  { id = "goods", setting = "mapGoods", label = "General goods and reagents", icon = TRACKING .. "Reagents", flag = "VENDOR" },
  { id = "classTrainer", setting = "mapClassTrainer", icon = TRACKING .. "Class", flag = "TRAINER" },
  { id = "professionTrainer", setting = "mapProfessionTrainer", label = "Profession trainer", icon = TRACKING .. "Profession", flag = "TRAINER" },
  { id = "banker", setting = "mapBanker", label = "Banker", icon = TRACKING .. "Banker", flag = "BANKER" },
  { id = "auctioneer", setting = "mapAuctioneer", label = "Auctioneer", icon = TRACKING .. "Auctioneer", flag = "AUCTIONEER" },
  { id = "stableMaster", setting = "mapStableMaster", label = "Stable master", icon = TRACKING .. "StableMaster", flag = "STABLEMASTER" },
  { id = "spiritHealer", setting = "mapSpiritHealer", label = "Spirit healer", icon = "Interface\\Icons\\Spell_Holy_Resurrection", flag = "SPIRIT_HEALER" },
  { id = "battlemaster", setting = "mapBattlemaster", label = "Battlemaster", icon = TRACKING .. "BattleMaster", flag = "BATTLEMASTER" },
}
-- The trainers' sub-names by profession skill line (Spells.lua SkillRank), and the ones anyone may learn.
local PROFESSIONS = {
  [171] = { "Alchem" }, [164] = { "Blacksmith" }, [333] = { "Enchant" }, [202] = { "Engineer" }, [182] = { "Herbalis" },
  [165] = { "Leatherwork" }, [186] = { "Mining", "Miner" }, [393] = { "Skinn" }, [197] = { "Tailor" },
  [129] = { "First Aid" }, [185] = { "Cook", "Chef" }, [356] = { "Fish" },
}
local SECONDARY = { [129] = true, [185] = true, [356] = true }
local GOODS = { "General Goods", "General Supplies", "Reagent", "Trade Supplies" }
local LETTER = { Horde = "H", Alliance = "A" }

local Townsfolk = { KINDS = KINDS }

local function friendly(npc, faction)
  return npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction]
end

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value, answer and answer.provenance
end

local function has(text, words)
  for _, w in ipairs(words) do if text and string.find(text, w, 1, true) then return true end end
  return false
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

-- The NPCs by flag and the mailboxes, read once: the NPC and object tables are long.
local byFlag, objects
local function people()
  if byFlag then return byFlag end
  local flags = ask("NpcFlags")
  if not flags then return {} end
  local masks = {}
  for _, kind in ipairs(KINDS) do if kind.flag then masks[kind.flag] = flags[kind.flag] end end
  byFlag = ask("NpcsWithFlags", masks) or {}
  return byFlag
end
local function things()
  if objects then return objects end
  objects = ask("ObjectsNamed", { Mailbox = true }) or {}
  return objects
end

-- Whether an NPC of a flag kind is one this character's pins of that kind show.
local function fits(kind, npc)
  if kind.id == "goods" then return has(npc.subName, GOODS) end
  if kind.id == "stableMaster" then return api.PlayerClass() == "HUNTER" end
  if kind.id == "flightMaster" then return not ns.Flights or ns.Flights.Serves(npc.id, api.PlayerFaction(), api.PlayerClass()) end
  if kind.id == "classTrainer" then
    local className = api.PlayerClassName()
    return className ~= nil and has(npc.subName, { className .. " Trainer" })
  end
  if kind.id == "professionTrainer" then
    if not npc.subName or has(npc.subName, { "Pet Trainer" }) then return false end
    for line, words in pairs(PROFESSIONS) do
      if (SECONDARY[line] or api.SkillRank(line)) and has(npc.subName, words) then return true end
    end
    return false
  end
  return true
end

--- The pins of every kind switched on for zone map `uiMapId`, and how many of each kind ({ [kind id] = n }).
function Townsfolk:PinsFor(uiMapId)
  local pins, counts, faction = {}, {}, api.PlayerFaction()
  local _, provenance = ask("NpcFlags")
  local world, minimap = ns.Features:IsOn("mapServicesWorld"), ns.Features:IsOn("mapServicesMinimap")
  for _, kind in ipairs(KINDS) do counts[kind.id] = 0 end
  if not provenance or not (world or minimap) then return pins, counts end
  local function add(kind, thing, label)
    if not friendly(thing, faction) then return end
    for _, p in ipairs(thing.points or {}) do
      if p.uiMapId == uiMapId then
        counts[kind.id] = counts[kind.id] + 1
        pins[#pins + 1] = { key = string.format("townsfolk:%s:%d:%d:%.3f:%.3f", kind.id, thing.id, uiMapId, p.x, p.y), point = p, label = "",
          title = thing.name, icon = kind.icon, world = world, minimap = minimap, lines = { { thing.name }, { label, 1, 1, 1 } },
          provenance = provenance }
      end
    end
  end
  for _, kind in ipairs(KINDS) do
    if ns.Features:IsOn(kind.setting) then
      local label = kind.label or ((api.PlayerClassName() or "Class") .. " trainer")
      if kind.object then
        for _, o in ipairs(things()[kind.object] or {}) do add(kind, o, label) end
      elseif kind.flag then
        for _, npc in ipairs(people()[kind.flag] or {}) do
          if fits(kind, npc) then add(kind, npc, label) end
        end
      else
        local supplies = ns.QuestiePolicy and ns.QuestiePolicy.supplies or {}
        local level = api.PlayerLevel() or 1
        local vendors = Townsfolk.SupplyVendors(supplies.food, level)
        for npcId in pairs(Townsfolk.SupplyVendors(supplies.drink, level)) do vendors[npcId] = true end
        for npcId in pairs(vendors) do
          local npc = ask("Npc", npcId)
          if npc then add(kind, npc, label) end
        end
      end
    end
  end
  return pins, counts
end

function Townsfolk:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  local pins, counts = self:PinsFor(uiMapId)
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("townsfolk", pins)
    local data = { uiMapId = uiMapId, count = count }
    for id, n in pairs(counts) do data[id] = n end
    ns.Journal:Append("townsfolk-pins", "map:" .. uiMapId, data)
  end)
end

--- Once per account and character: where the old "townsfolkPins" switch was off, the kinds it covered (flight
--- masters, innkeepers, food) start off too, unless already set.
function Townsfolk.Migrate()
  local settings = ns.Settings
  local store = settings.adapter
  if not store or settings:Remembered("townsfolkMigrated") then return end
  for _, target in ipairs({ "account", "character" }) do
    if store:Read("townsfolkPins", target) == false then
      for _, kind in ipairs(KINDS) do
        if kind.legacy and store:Read(kind.setting, target) == nil then settings:Set(kind.setting, false, target) end
      end
    end
  end
  settings:Remember("townsfolkMigrated", true)
end

local refresh = api.Protect("townsfolk pins", function() Townsfolk:Refresh() end)
for _, event in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED" }) do ns.Events:On(event, refresh) end
ns.Events:On("PLAYER_LOGIN", api.Protect("townsfolk migrate", Townsfolk.Migrate))
-- The first read walks every NPC; it waits until the login burst has passed.
ns.Events:On("PLAYER_ENTERING_WORLD", function() api.After(5, refresh) end)
for _, kind in ipairs(KINDS) do ns.Features:OnChange(kind.setting, refresh) end
ns.Features:OnChange("mapServicesWorld", refresh)
ns.Features:OnChange("mapServicesMinimap", refresh)

ns.Townsfolk = Townsfolk
ns.Boot:Step("Features\\Quests\\Townsfolk.lua")
