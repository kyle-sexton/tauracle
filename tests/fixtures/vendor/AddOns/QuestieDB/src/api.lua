-- licence: GPL-3.0 QuestieDB, cut down to the lines tools/vendor.mjs and tools/route.mjs read
local ADDON_NAME, LibQuestieDB = ...
for _, entityType in ipairs({ { name = "Quest" } }) do
    _G[entityType.name .. "DB"] = entity
end
_G.LibQuestieDB = LibQuestieDB
