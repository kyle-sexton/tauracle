-- The only file that calls game APIs. Everything else asks this table, so tests swap in a stub.
-- A value the game marks secret (Midnight-era restriction) comes back as nil.
local _, ns = ...

local function plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local ClientApi = {}

function ClientApi.Now() return time() end
function ClientApi.InCombat() return plain(InCombatLockdown()) == true end
function ClientApi.PlayerMapId() return plain(C_Map.GetBestMapForUnit("player")) end
function ClientApi.PlayerLevel() return plain(UnitLevel("player")) end
function ClientApi.PlayerName() return plain(UnitName("player")) end

function ClientApi.PlayerClass()
  local _, classFile = UnitClass("player")
  return plain(classFile)
end

function ClientApi.PlayerFaction() return plain(UnitFactionGroup("player")) end

function ClientApi.PlayerRaceId()
  local _, _, raceId = UnitRace("player")
  return plain(raceId)
end

function ClientApi.PlayerClassId()
  local _, _, classId = UnitClass("player")
  return plain(classId)
end

function ClientApi.IsQuestCompleted(questId)
  return plain(C_QuestLog.IsQuestFlaggedCompleted(questId)) == true
end

function ClientApi.IsQuestInLog(questId)
  return plain(C_QuestLog.GetLogIndexForQuestID(questId)) ~= nil
end

--- { itemId, equipLoc, classId, subclassId } for an item link, or nil.
function ClientApi.ItemInfo(link)
  local itemId, _, _, equipLoc, _, classId, subclassId = C_Item.GetItemInfoInstant(link)
  if not itemId then return nil end
  return { itemId = itemId, equipLoc = equipLoc, classId = classId, subclassId = subclassId }
end

function ClientApi.ItemStats(link) return C_Item.GetItemStats(link) or {} end
function ClientApi.EquippedLink(slot) return GetInventoryItemLink("player", slot) end
function ClientApi.ItemName(link) return (C_Item.GetItemInfo(link)) end

function ClientApi.QuestChoiceLinks()
  local links = {}
  for i = 1, GetNumQuestChoices() do links[i] = GetQuestItemLink("choice", i) end
  return links
end

function ClientApi.QuestId() return GetQuestID() end

function ClientApi.RewardButton(index)
  local frame = QuestInfoRewardsFrame
  return frame and frame.RewardButtons and frame.RewardButtons[index] or _G["QuestInfoRewardsFrameQuestInfoItem" .. index]
end

--- Calls handler(tooltip, itemLink) after the game fills any item tooltip.
function ClientApi.OnItemTooltip(handler)
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
    local _, link = tooltip:GetItem()
    if link then handler(tooltip, link) end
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

function ClientApi.HasBit(mask, bitValue) return bit.band(mask, bitValue) ~= 0 end

function ClientApi.CreateFrame(...) return CreateFrame(...) end
function ClientApi.Print(text) DEFAULT_CHAT_FRAME:AddMessage(text) end
function ClientApi.Library(name) return LibStub and LibStub(name, true) end
function ClientApi.Global(name) return _G[name] end

function ClientApi.RegisterSlash(key, command, handler)
  _G["SLASH_" .. key .. "1"] = command
  SlashCmdList[key] = handler
end

ns.ClientApi = ClientApi
