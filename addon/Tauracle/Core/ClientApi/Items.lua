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

--- Links on the default auction house's browse page, or nil while it is closed or this client lacks the list calls.
function ClientApi.AuctionLinks()
  if not (AuctionFrame and AuctionFrame:IsShown() and type(GetNumAuctionItems) == "function"
    and type(GetAuctionItemLink) == "function") then return nil end
  local links = {}
  for i = 1, (GetNumAuctionItems("list") or 0) do
    local link = plain(GetAuctionItemLink("list", i))
    if link then links[#links + 1] = link end
  end
  return links
end

ns.Boot:Step("Core\\ClientApi\\Items.lua")
