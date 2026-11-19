-- Quest and route automation (Features/Automation): the acting calls the player allowed (AC10; Q6, Q7), listed under
-- "automation" in tools/acting-apis.json with this file as the only one allowed to make them; npm test fails a call
-- anywhere else. A call this client lacks makes its wrapper return false.
local _, ns = ...
local ClientApi = ns.ClientApi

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

--- Sells every poor-quality item to the open merchant, when the game allows it now (as installed EnhanceQoLVendor
--- does on MERCHANT_SHOW).
function ClientApi.SellJunk()
  if not (C_MerchantFrame and C_MerchantFrame.SellAllJunkItems) then return false end
  if C_MerchantFrame.IsSellAllJunkEnabled and not C_MerchantFrame.IsSellAllJunkEnabled() then return false end
  C_MerchantFrame.SellAllJunkItems()
  return true
end

ns.Boot:Step("Core\\ClientApi\\Automation.lua")
