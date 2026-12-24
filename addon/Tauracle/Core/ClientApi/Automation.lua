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

function ClientApi.FlyToNode(index)
  TakeTaxiNode(index)
  return true
end

function ClientApi.ConfirmHearth()
  if not ConfirmBinder then return false end
  ConfirmBinder()
  if StaticPopup_Hide then StaticPopup_Hide("CONFIRM_BINDER") end
  return true
end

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
  if SetAbandonQuest then
    SetAbandonQuest()
  elseif C_QuestLog.SetAbandonQuest then
    C_QuestLog.SetAbandonQuest()
  else
    return false
  end
  if AbandonQuest then
    AbandonQuest()
  elseif C_QuestLog.AbandonQuest then
    C_QuestLog.AbandonQuest()
  else
    return false
  end
  return true
end

function ClientApi.SellJunk()
  if not (C_MerchantFrame and C_MerchantFrame.SellAllJunkItems) then return false end
  if C_MerchantFrame.IsSellAllJunkEnabled and not C_MerchantFrame.IsSellAllJunkEnabled() then return false end
  C_MerchantFrame.SellAllJunkItems()
  return true
end

function ClientApi.StageTalent(node)
  if not (C_Traits and C_Traits.PurchaseRank) then return false end
  return plain(C_Traits.PurchaseRank(node.configId, node.nodeId)) == true
end

local function savedConfig(configId)
  if
    not (
      C_SpecializationInfo
      and C_SpecializationInfo.GetSpecialization
      and C_ClassTalents.GetLastSelectedSavedConfigID
    )
  then
    return nil
  end
  local spec = plain(C_SpecializationInfo.GetSpecialization())
  local specId = spec and plain(C_SpecializationInfo.GetSpecializationInfo(spec))
  if not specId then return nil end
  local saved = plain(C_ClassTalents.GetLastSelectedSavedConfigID(specId))
  local starter = Constants and Constants.TraitConsts and Constants.TraitConsts.STARTER_BUILD_TRAIT_CONFIG_ID
  if saved == configId or saved == starter then return nil end
  return saved
end

function ClientApi.CommitTalents()
  if not (C_ClassTalents and C_ClassTalents.CommitConfig and C_ClassTalents.GetActiveConfigID) then return false end
  local configId = plain(C_ClassTalents.GetActiveConfigID())
  if not configId then return false end
  if plain(C_ClassTalents.CommitConfig(savedConfig(configId))) == true then return true end
  if C_Traits and C_Traits.RollbackConfig then C_Traits.RollbackConfig(configId) end
  return false
end

ns.Boot:Step("Core\\ClientApi\\Automation.lua")
