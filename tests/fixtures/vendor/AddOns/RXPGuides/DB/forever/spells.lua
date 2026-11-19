-- synthetic
-- Invented ids in the shape tools/vendor.mjs reads: a Forever-gated defaultSpellList keyed by race or class, then level.
local _, addon = ...
if addon.game ~= "FOREVER" or addon.player.season == 2 then return end

C_Spell.RequestLoadSpellData(2575)

local s = {}
addon.defaultSpellList = s

s["Tauren"] = {
    [8] = {2551},
}
s["DRUID"] = {
    [1] = {1126},
    [4] = {774, 8921},
}
