-- Quest automation (Features/Automation): the acting calls the player allowed (AC10), listed under "automation" in
-- tools/acting-apis.json with this file as the only one allowed to make them; npm test fails a call anywhere else.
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

ns.Boot:Step("Core\\ClientApi\\Automation.lua")
