local _, ns = ...

local data = ns.ClientApi.Global("TauracleData")
local gear = type(data) == "table" and data.gear

if type(gear) == "table" then
  ns.PawnScales = gear.pawn
  ns.RXPStatWeights = gear.leveling
end

ns.Boot:Step("Sources\\TauracleData\\Gear.lua")
