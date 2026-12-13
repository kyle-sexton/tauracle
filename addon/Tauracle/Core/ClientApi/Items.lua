local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.ItemInfo(link)
  local itemId, _, _, equipLoc, _, classId, subclassId = C_Item.GetItemInfoInstant(link)
  if not itemId then return nil end
  return { itemId = itemId, equipLoc = equipLoc, classId = classId, subclassId = subclassId }
end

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

function ClientApi.ItemLoaded(link) return C_Item.GetItemInfo(link) ~= nil end

function ClientApi.ItemSellPrice(link) return plain((select(11, C_Item.GetItemInfo(link)))) end

function ClientApi.ItemQuality(link) return plain((select(3, C_Item.GetItemInfo(link)))) end

function ClientApi.ItemMinLevel(link) return plain((select(5, C_Item.GetItemInfo(link)))) end

function ClientApi.ItemTooltipLines(link)
  local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link)
  local lines = {}
  for i, line in ipairs(data and data.lines or {}) do lines[i] = { left = plain(line.leftText), right = plain(line.rightText) } end
  return lines
end

function ClientApi.ItemTextFormats()
  return { damage = DAMAGE_TEMPLATE, singleDamage = SINGLE_DAMAGE_TEMPLATE, schoolDamage = DAMAGE_TEMPLATE_WITH_SCHOOL, speed = SPEED,
    random = ITEM_RANDOM_ENCHANT, unique = ITEM_UNIQUE, uniqueEquipped = ITEM_UNIQUE_EQUIPPABLE,
    classes = ITEM_CLASSES_ALLOWED, skill = ITEM_MIN_SKILL, standing = ITEM_REQ_REPUTATION }
end

function ClientApi.CanDualWield() return plain(CanDualWield()) == true end

function ClientApi.TooltipBorder(tooltip, r, g, b)
  if tooltip.NineSlice and tooltip.NineSlice.SetBorderColor then tooltip.NineSlice:SetBorderColor(r, g, b, 1) end
end

function ClientApi.LootRollLink(rollId) return plain(GetLootRollItemLink(rollId)) end

function ClientApi.LootRollFrame(rollId)
  for i = 1, (NUM_GROUP_LOOT_FRAMES or 4) do
    local frame = _G["GroupLootFrame" .. i]
    if frame and frame:IsShown() and frame.rollID == rollId then return frame end
  end
  return nil
end

local PLAYER_TOOLTIPS = { GameTooltip = true, ItemRefTooltip = true }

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

--- Every distinct item in the bags: { { id, spell, questId, active } }, spell the name of the item's use spell (nil when
--- it has none or is not loaded yet), questId the quest the client ties the item to and active whether that quest is in
--- the log (C_Container.GetContainerItemQuestInfo: an item with a questId and active false starts that quest). Both
--- calls as EnhanceQoLQuickActions/QuestItems.lua reads them on Forever.
function ClientApi.BagItems()
  local list, seen = {}, {}
  local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  local questInfo = C_Container.GetContainerItemQuestInfo
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local id = plain(C_Container.GetContainerItemID(bag, slot))
      if id and not seen[id] then
        seen[id] = true
        local info = questInfo and questInfo(bag, slot)
        list[#list + 1] = { id = id, spell = itemSpell and plain((itemSpell(id))) or nil,
          questId = info and plain(info.questID) or nil, active = info ~= nil and plain(info.isActive) == true }
      end
    end
  end
  return list
end

function ClientApi.BagUsables()
  local list, seen = {}, {}
  local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local id = plain(C_Container.GetContainerItemID(bag, slot))
      if id and not seen[id] then
        seen[id] = true
        local name, _, _, _, minLevel = C_Item.GetItemInfo(id)
        if plain(name) then
          list[#list + 1] = { id = id, name = plain(name), minLevel = plain(minLevel) or 0,
            spell = itemSpell and plain((itemSpell(id))) or nil }
        end
      end
    end
  end
  return list
end

--- The usable item the quest log names for each quest in it: { [questId] = itemId } (GetQuestLogSpecialItemInfo, as
--- Questie's tracker reads it), leaving out a finished quest's item unless the log says to show it when complete; {}
--- on a client without the call.
function ClientApi.QuestLogSpecialItems()
  local out = {}
  if type(GetQuestLogSpecialItemInfo) ~= "function" then return out end
  local count = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or GetNumQuestLogEntries()
  for i = 1, plain(count) or 0 do
    local info = C_QuestLog.GetInfo and C_QuestLog.GetInfo(i)
    local questId = info and not plain(info.isHeader) and plain(info.questID)
    if questId and questId ~= 0 then
      local link, _, _, showWhenComplete = GetQuestLogSpecialItemInfo(i)
      local itemId = tonumber(string.match(plain(link) or "", "item:(%d+)") or "")
      if itemId and (not ClientApi.IsQuestComplete(questId) or plain(showWhenComplete)) then out[questId] = itemId end
    end
  end
  return out
end

function ClientApi.TrackerQuests(questIds)
  local out = {}
  local watchType = C_QuestLog and C_QuestLog.GetQuestWatchType
  local tracker = ObjectiveTrackerFrame
  if type(watchType) ~= "function" then return out end
  if tracker and tracker.IsShown and not tracker:IsShown() then return out end
  if tracker and tracker.IsCollapsed and tracker:IsCollapsed() then return out end
  for _, questId in ipairs(questIds or {}) do
    -- Watch type 0 is a watch: https://warcraft.wiki.gg/wiki/API_C_QuestLog.GetQuestWatchType
    if plain(watchType(questId)) ~= nil then out[questId] = true end
  end
  return out
end

--- Shows the game's tooltip for an item beside `owner`, then each of `lines` (gray) under it. Read only.
function ClientApi.ShowItemTooltip(owner, itemId, lines)
  if not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(itemId)
  for _, line in ipairs(lines or {}) do GameTooltip:AddLine(line, 0.8, 0.8, 0.8, true) end
  GameTooltip:Show()
end

function ClientApi.ItemCount(itemId)
  local count = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemId) or (GetItemCount and GetItemCount(itemId))
  return plain(count) or 0
end

function ClientApi.ItemIcon(itemId)
  return (C_Item and C_Item.GetItemIconByID and plain(C_Item.GetItemIconByID(itemId))) or 134400
end

function ClientApi.MerchantLinks()
  if not (MerchantFrame and MerchantFrame:IsShown()) then return nil end
  local links = {}
  for i = 1, (GetMerchantNumItems() or 0) do
    local link = plain(GetMerchantItemLink(i))
    if link then links[#links + 1] = link end
  end
  return links
end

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
