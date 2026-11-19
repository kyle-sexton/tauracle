local ADDON_NAME, LibQuestieDB = ...
for _, entityType in ipairs({ { name = "Quest" } }) do
    _G[entityType.name .. "DB"] = entity
end
_G.LibQuestieDB = LibQuestieDB
