local _, ns = ...

local data = ns.ClientApi.Global("TauracleData")
local policy = type(data) == "table" and data.policy

if type(policy) == "table" then
  ns.QuestiePolicy = policy.questie
  ns.RXPTrainerSpells = policy.rxpTrainer
end
if ns.QuestiePolicy == nil then ns.Boot:Step("missing:QuestiePolicy") end

ns.Boot:Step("Sources\\TauracleData\\Policy.lua")
