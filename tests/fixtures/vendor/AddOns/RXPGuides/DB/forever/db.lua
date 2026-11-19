-- synthetic
-- Invented rows in the shape tools/vendor.mjs reads: other tables around the two emergency literals, a race key with a space.
local _, addon = ...
if addon.game ~= "FOREVER" then return end

addon.mapId = { ["Elwynn Forest"] = 1429 }

addon.emergencyItems = {
    [118] = "minor healing potion",
    [1251] = "linen bandage",
    [6898] = "orb of soran'ruk"
}

addon.emergencySpells = {
    professions = {},
    ['Tauren'] = {[20549] = "Warstomp"},
    ['Night Elf'] = {
        [20580] = "shadowmeld"
    },
    ['DRUID'] = {
        [22812] = "barkskin"
    }
}

addon.dungeonIcons = { loot = 133639 }
