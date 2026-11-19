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

--- The item's stats, without any the game marks secret.
function ClientApi.ItemStats(link)
  local stats = {}
  for key, value in pairs(C_Item.GetItemStats(link) or {}) do
    if plain(key) ~= nil and plain(value) ~= nil then stats[key] = value end
  end
  return stats
end
function ClientApi.EquippedLink(slot) return GetInventoryItemLink("player", slot) end
function ClientApi.ItemName(link) return (C_Item.GetItemInfo(link)) end

--- Calls handler(tooltip, itemLink) after the game fills any item tooltip.
function ClientApi.OnItemTooltip(handler)
  local safe = ClientApi.Protect("item tooltip", handler)
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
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

ns.Boot:Step("Core\\ClientApi\\Items.lua")
