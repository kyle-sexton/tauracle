-- licence: MIT GatherLite (Wuild), cut down to the shape tools/vendor.mjs reads
local name, _GatherLite = ...;

_GatherLite.iconPath = "Interface\\AddOns\\" .. _GatherLite.name .. "\\icons\\"

_GatherLite.nodeDB = {}

local function InsertObject(type, ids, name, icon, levels, aliases, nameMatchMapID)
    table.insert(_GatherLite.nodeDB, {
        type = type,
        id = ids,
        name = name,
        icon = icon:match("^Interface\\") and icon or (_GatherLite.iconPath .. icon),
        levels = levels,
        aliases = aliases,
        nameMatchMapID = nameMatchMapID
    })
end

InsertObject("ore", { 1731, 2055 }, "copper_vein", "Ore\\copper", { 1, 25, 50, 100 }, { "weak_copper_vein" })
InsertObject("herb", { 1617 }, "silverleaf", "Herb\\silverleaf", { 1, 25, 50, 100 })
InsertObject("container", { 2843 }, "battered_chest", "Open\\Chest", nil)
InsertObject("fishing", { 180582 }, "oily_blackmouth_school", "Fish\\fish", nil)
