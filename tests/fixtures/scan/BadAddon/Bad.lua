-- synthetic
-- GetQuestReward(9) in a comment is not a call
local msg = "GetQuestReward(9) in a string is not a call"
local pick = C_Container.UseContainerItem
GetQuestReward(1)
local a = 7 // 2
goto done
::done::
TakeTaxiNode(3)
local target = TargetUnit
RunMacro("TAUR_Builder")
CastSpell(1, "spell")
LootSlot(1)
CreateMacro("TAUR_X", "INV_MISC_QUESTIONMARK", "/cast x", true)
local place = PlaceAction
local ok = api.CreateMacro
local cast = _G.CastSpellByName
_G["TakeTaxiNode"](1)
local name = 'AcceptQuest'
C_GossipInfo["SelectOption"](2)
local deny = _G . RunMacroText
local c = C_Container; c.UseContainerItem(0, 1)
local f = _G["C_Container"]; f.UseContainerItem(0, 1)
local g = _G; g.TargetUnit("x"); g.CastSpellByName("x")
local api = C_QuestLog; api.AbandonQuest()
local line = "reward " .. GetQuestReward(1)
