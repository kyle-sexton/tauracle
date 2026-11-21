-- Items, bags and item tooltips.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- { itemId, equipLoc, classId, subclassId } for an item link, or nil.
function ClientApi.ItemInfo(link)
  local itemId, _, _, equipLoc, _, classId, subclassId = C_Item.GetItemInfoInstant(link)
  if not itemId then return nil end
  return { itemId = itemId, equipLoc = equipLoc, classId = classId, subclassId = subclassId }
end

--- The item's stats, without any the game marks secret; nil while the game has no data for the item yet.
function ClientApi.ItemStats(link)
  local raw = C_Item.GetItemStats(link)
  if raw == nil then return nil end
  local stats = {}
  for key, value in pairs(raw) do
    if plain(key) ~= nil and plain(value) ~= nil then stats[key] = value end
  end
  return stats
end
function ClientApi.EquippedLink(slot) return GetInventoryItemLink("player", slot) end
function ClientApi.ItemName(link) return (C_Item.GetItemInfo(link)) end

--- Whether the game has the item's data cached (name, sell price, tooltip); false asks it to load.
function ClientApi.ItemLoaded(link) return C_Item.GetItemInfo(link) ~= nil end

--- What a vendor pays for the item, in copper, or nil while it is not loaded.
function ClientApi.ItemSellPrice(link) return plain((select(11, C_Item.GetItemInfo(link)))) end

--- An item's quality (0 poor .. 3 rare, 4 epic), nil until the game has loaded it.
function ClientApi.ItemQuality(link) return plain((select(3, C_Item.GetItemInfo(link)))) end

--- The item's tooltip text as { left, right } per line, read without showing a tooltip; {} on a client without
--- C_TooltipInfo (it ships with TooltipDataProcessor, which OnItemTooltip already needs).
function ClientApi.ItemTooltipLines(link)
  local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link)
  local lines = {}
  for i, line in ipairs(data and data.lines or {}) do lines[i] = { left = plain(line.leftText), right = plain(line.rightText) } end
  return lines
end

--- The client's own format strings for weapon lines, so the tooltip reader matches the game's language.
function ClientApi.ItemTextFormats()
  return { damage = DAMAGE_TEMPLATE, singleDamage = SINGLE_DAMAGE_TEMPLATE, schoolDamage = DAMAGE_TEMPLATE_WITH_SCHOOL, speed = WEAPON_SPEED }
end

--- Colours the tooltip's border (r, g, b from 0 to 1); white is the game's default.
function ClientApi.TooltipBorder(tooltip, r, g, b)
  if tooltip.NineSlice and tooltip.NineSlice.SetBorderColor then tooltip.NineSlice:SetBorderColor(r, g, b, 1) end
end

--- The link of the item a loot roll is for, or nil.
function ClientApi.LootRollLink(rollId) return plain(GetLootRollItemLink(rollId)) end

--- The group loot frame showing a roll, or nil.
function ClientApi.LootRollFrame(rollId)
  for i = 1, (NUM_GROUP_LOOT_FRAMES or 4) do
    local frame = _G["GroupLootFrame" .. i]
    if frame and frame:IsShown() and frame.rollID == rollId then return frame end
  end
  return nil
end

-- The tooltips a player reads. Hidden scanning tooltips (Pawn's PawnPrivateTooltip1, other addons' bag scanners)
-- also raise the item post-call; a line added there would land in text another addon is parsing.
local PLAYER_TOOLTIPS = { GameTooltip = true, ItemRefTooltip = true }

--- Calls handler(tooltip, itemLink) after the game fills an item tooltip the player sees.
function ClientApi.OnItemTooltip(handler)
  local safe = ClientApi.Protect("item tooltip", handler)
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
    local named, name = pcall(tooltip.GetName, tooltip)
    if not (named and PLAYER_TOOLTIPS[name]) then return end
    local ok, _, link = pcall(tooltip.GetItem, tooltip)
    link = ok and plain(link) or nil
    if link then safe(tooltip, link) end
  end)
end

--- Calls handler(tooltip, title) after the game fills the tooltip of a world object or of a minimap tracking dot
--- (GatherLite main.lua hooks the same two data types); `title` is its first line without colour or texture codes.
function ClientApi.OnObjectTooltip(handler)
  local types = Enum and Enum.TooltipDataType
  if not (TooltipDataProcessor and types) then return end
  local safe = ClientApi.Protect("object tooltip", handler)
  local function post(tooltip, data)
    if tooltip ~= GameTooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
    local lines = data and plain(data.lines)
    local title = lines and lines[1] and plain(lines[1].leftText)
    if type(title) ~= "string" then return end
    title = title:gsub("|A.-|a", ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$")
    safe(tooltip, title)
  end
  for _, kind in ipairs({ "MinimapMouseover", "Object" }) do
    if types[kind] then TooltipDataProcessor.AddTooltipPostCall(types[kind], post) end
  end
end

--- Calls handler(tooltip, npcId) after the game fills a creature's tooltip, outside instances (Forever makes unit
--- data secret there, as Questie's Tooltips/Tooltip.lua guards).
function ClientApi.OnUnitTooltip(handler)
  local types = Enum and Enum.TooltipDataType
  if not (TooltipDataProcessor and types and types.Unit) then return end
  local safe = ClientApi.Protect("unit tooltip", handler)
  TooltipDataProcessor.AddTooltipPostCall(types.Unit, function(tooltip)
    if tooltip ~= GameTooltip or ClientApi.InInstance() then return end
    local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
    local guid = ok and unit and plain(UnitGUID(unit))
    local npcId = ClientApi.NpcIdFromGuid(guid)
    if npcId then safe(tooltip, npcId) end
  end)
end

--- The NPC id in a creature GUID ("Creature-0-...-<npcId>-<spawn>"), or nil for a player or pet.
function ClientApi.NpcIdFromGuid(guid)
  if type(guid) ~= "string" then return nil end
  local kind, id = string.match(guid, "^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
  return nil
end

function ClientApi.BagLinks()
  local links = {}
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local link = C_Container.GetContainerItemLink(bag, slot)
      if link then links[#links + 1] = link end
    end
  end
  return links
end

--- How many poor-quality (grey) items with a sell price the bags hold, in stacks.
function ClientApi.JunkCount()
  local count = 0
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and plain(info.quality) == 0 and not plain(info.hasNoValue) then count = count + 1 end
    end
  end
  return count
end

--- The bags' consumables (item class 0, any subclass: a client may file food under a subclass other than 5, Food &
--- Drink), once per id: { id, name, minLevel, subclass, spell, text }, spell the name of the item's use spell ("Food",
--- "Drink", "Refreshment"), text its tooltip's left lines joined by newlines; spell and text nil while not loaded.
function ClientApi.BagConsumables()
  local list, seen = {}, {}
  local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local id = plain(C_Container.GetContainerItemID(bag, slot))
      if id and not seen[id] then
        seen[id] = true
        local name, _, _, _, minLevel, _, _, _, _, _, _, classId, subclassId = C_Item.GetItemInfo(id)
        if plain(classId) == 0 and plain(name) then
          local lines = {}
          for _, line in ipairs(ClientApi.ItemTooltipLines("item:" .. id)) do lines[#lines + 1] = line.left end
          list[#list + 1] = { id = id, name = plain(name), minLevel = plain(minLevel) or 0, subclass = plain(subclassId),
            spell = itemSpell and plain((itemSpell(id))), text = #lines > 0 and table.concat(lines, "\n") or nil }
        end
      end
    end
  end
  return list
end

--- How many of item `itemId` the bags hold.
function ClientApi.ItemCount(itemId)
  local count = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemId) or (GetItemCount and GetItemCount(itemId))
  return plain(count) or 0
end

function ClientApi.ItemIcon(itemId)
  return (C_Item and C_Item.GetItemIconByID and plain(C_Item.GetItemIconByID(itemId))) or 134400
end

--- Links of the open merchant's wares, or nil while no merchant window is open.
function ClientApi.MerchantLinks()
  if not (MerchantFrame and MerchantFrame:IsShown()) then return nil end
  local links = {}
  for i = 1, (GetMerchantNumItems() or 0) do
    local link = plain(GetMerchantItemLink(i))
    if link then links[#links + 1] = link end
  end
  return links
end

--- Links of the items on the auction house's browse page (Blizzard_AuctionHouseUI), or nil while it is closed or
--- this client lacks C_AuctionHouse. The results name item keys, read as "item:<id>" with any random suffix in the
--- seventh field: the link when the client has the item cached, else that item string, which the item calls accept.
function ClientApi.AuctionLinks()
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown() and C_AuctionHouse
    and type(C_AuctionHouse.GetBrowseResults) == "function") then return nil end
  local links = {}
  for _, result in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
    local key = result.itemKey
    local id, suffix = key and plain(key.itemID), key and plain(key.itemSuffix) or 0
    if id then
      local item = suffix ~= 0 and string.format("item:%d::::::%d", id, suffix) or "item:" .. id
      links[#links + 1] = plain((select(2, C_Item.GetItemInfo(item)))) or item
    end
  end
  return links
end

--- Links of the open loot window's items (GetLootSlotLink reads a slot; it loots nothing), or nil without the calls.
function ClientApi.LootLinks()
  if type(GetNumLootItems) ~= "function" or type(GetLootSlotLink) ~= "function" then return nil end
  local links = {}
  for slot = 1, (plain(GetNumLootItems()) or 0) do
    local link = plain(GetLootSlotLink(slot))
    if link then links[#links + 1] = link end
  end
  return links
end

ns.Boot:Step("Core\\ClientApi\\Items.lua")
