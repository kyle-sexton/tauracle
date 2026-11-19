-- synthetic
-- Invented weights in the shape tools/vendor.mjs reads: a Forever-gated table of level-banded weight sets.
local _, addon = ...

if addon.game ~= "FOREVER" then return end

addon.statWeights = {
    ['Druid Speedrun 10-19 - Feral Combat'] = {
        ['Title'] = "Druid Speedrun 10-19",
        ['Class'] = "Druid",
        ['Spec'] = "Feral Combat",
        ['MIN_LEVEL'] = 10,
        ['MAX_LEVEL'] = 19,
        ['Kind'] = "Speedrun",
        ['ITEM_MOD_STRENGTH_SHORT'] = 2.00,
        ['ITEM_MOD_SPIRIT_SHORT'] = 0.00,
        ['ITEM_MOD_DAMAGE_PER_SECOND_SHORT'] = 14.00,
    },
    ['Priest Hardcore 10-19 - Discipline '] = {
        ['Title'] = "Priest Hardcore 10-19",
        ['Class'] = "Priest",
        ['Spec'] = "Discipline ",
        ['MIN_LEVEL'] = 10,
        ['MAX_LEVEL'] = 19,
        ['Kind'] = "Hardcore",
        ['ITEM_MOD_INTELLECT_SHORT'] = 1.50,
    },
    ['Warrior Speedrun 1-9'] = {
        ['Title'] = "Warrior Speedrun 1-9",
        ['Class'] = "Warrior",
        ['MIN_LEVEL'] = 1,
        ['MAX_LEVEL'] = 9,
        ['Kind'] = "Speedrun",
        ['ITEM_MOD_STRENGTH_SHORT'] = 1.25,
    },
}
