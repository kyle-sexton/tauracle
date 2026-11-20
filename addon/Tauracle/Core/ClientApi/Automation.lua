-- Quest and route automation (Features/Automation): the acting calls the player allowed (AC10; Q6, Q7), listed under
-- "automation" in tools/acting-apis.json with this file as the only one allowed to make them; npm test fails a call
-- anywhere else. A call this client lacks makes its wrapper return false.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.ModifierHeld() return IsControlKeyDown() == true end
function ClientApi.AcceptQuest() AcceptQuest() end
function ClientApi.CompleteQuest() CompleteQuest() end
function ClientApi.TakeReward(choice) GetQuestReward(choice) end
function ClientApi.SelectGossipActiveQuest(id) C_GossipInfo.SelectActiveQuest(id) end
function ClientApi.SelectGossipAvailableQuest(id) C_GossipInfo.SelectAvailableQuest(id) end
function ClientApi.SelectActiveQuest(index) SelectActiveQuest(index) end
function ClientApi.SelectAvailableQuest(index) SelectAvailableQuest(index) end

--- Flies to taxi node `index` of the open flight map.
function ClientApi.FlyToNode(index)
  TakeTaxiNode(index)
  return true
end

--- Confirms the innkeeper's "make this inn your home" prompt.
function ClientApi.ConfirmHearth()
  if not ConfirmBinder then return false end
  ConfirmBinder()
  if StaticPopup_Hide then StaticPopup_Hide("CONFIRM_BINDER") end
  return true
end

--- Picks an open gossip's option: by its gossipOptionID, else by its orderIndex (RXPGuides' functions.lua
--- GossipSelectOption order). Called unconfirmed, as installed DialogueUI's auto-select does (DialogueUI.lua
--- 1211-1225), so an option that costs money or asks to confirm still shows the game's prompt to the player.
function ClientApi.PickGossipOption(option)
  if option.id and C_GossipInfo.SelectOption then
    C_GossipInfo.SelectOption(option.id)
    return true
  end
  if option.order and C_GossipInfo.SelectOptionByIndex then
    C_GossipInfo.SelectOptionByIndex(option.order)
    return true
  end
  return false
end

--- Abandons a quest in the log, as installed Questie's BreadcrumbQuests.AbandonQuest does (QuestieCompat.lua :507-517,
--- :1176-1237): select it (by quest id where C_QuestLog.SetSelectedQuest exists, else by its log index, read now), mark it
--- and abandon it, bare calls first. False when it is not in the log or this client lacks the calls.
function ClientApi.AbandonQuest(questId)
  local index = plain(C_QuestLog.GetLogIndexForQuestID(questId))
  if not index then return false end
  if C_QuestLog.SetSelectedQuest then
    C_QuestLog.SetSelectedQuest(questId)
  elseif SelectQuestLogEntry then
    SelectQuestLogEntry(index)
  else
    return false
  end
  if SetAbandonQuest then SetAbandonQuest() elseif C_QuestLog.SetAbandonQuest then C_QuestLog.SetAbandonQuest() else return false end
  if AbandonQuest then AbandonQuest() elseif C_QuestLog.AbandonQuest then C_QuestLog.AbandonQuest() else return false end
  return true
end

--- Sells every poor-quality item to the open merchant, when the game allows it now (as installed EnhanceQoLVendor
--- does on MERCHANT_SHOW).
function ClientApi.SellJunk()
  if not (C_MerchantFrame and C_MerchantFrame.SellAllJunkItems) then return false end
  if C_MerchantFrame.IsSellAllJunkEnabled and not C_MerchantFrame.IsSellAllJunkEnabled() then return false end
  C_MerchantFrame.SellAllJunkItems()
  return true
end

--- Stages one rank of a trait node (Spells.lua TalentNode) in the active config, as installed
--- EllesmereUIForeverEssentials_ClassicTalents.lua stages a click (:121). True when the game took it.
function ClientApi.StageTalent(node)
  if not (C_Traits and C_Traits.PurchaseRank) then return false end
  return plain(C_Traits.PurchaseRank(node.configId, node.nodeId)) == true
end

-- The saved loadout the commit also saves into, as EllesmereUIForeverEssentials_ClassicTalents.lua (:313-321) picks
-- it: the one the game's talent window has selected for this spec, nil for the default loadout (the active config
-- itself is no saved loadout).
local function savedConfig(configId)
  if not (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization and C_ClassTalents.GetLastSelectedSavedConfigID) then return nil end
  local spec = plain(C_SpecializationInfo.GetSpecialization())
  local specId = spec and plain(C_SpecializationInfo.GetSpecializationInfo(spec))
  if not specId then return nil end
  local saved = plain(C_ClassTalents.GetLastSelectedSavedConfigID(specId))
  local starter = Constants and Constants.TraitConsts and Constants.TraitConsts.STARTER_BUILD_TRAIT_CONFIG_ID
  if saved == configId or saved == starter then return nil end
  return saved
end

--- Learns the staged ranks (EllesmereUIForeverEssentials_ClassicTalents.lua :327); a refused commit (combat, an
--- encounter) drops them again. True when the game saved them.
function ClientApi.CommitTalents()
  if not (C_ClassTalents and C_ClassTalents.CommitConfig and C_ClassTalents.GetActiveConfigID) then return false end
  local configId = plain(C_ClassTalents.GetActiveConfigID())
  if not configId then return false end
  if plain(C_ClassTalents.CommitConfig(savedConfig(configId))) == true then return true end
  if C_Traits and C_Traits.RollbackConfig then C_Traits.RollbackConfig(configId) end
  return false
end

ns.Boot:Step("Core\\ClientApi\\Automation.lua")
