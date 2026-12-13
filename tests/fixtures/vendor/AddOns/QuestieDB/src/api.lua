-- licence: GPL-3.0 QuestieDB, cut down to the lines tools/vendor.mjs and tools/route.mjs read
local ADDON_NAME, LibQuestieDB = ...
for _, entityType in ipairs({ { name = "Quest" } }) do
    _G[entityType.name .. "DB"] = entity
end
_G.GetLibQuestieDB = getLibQuestieDB
local globalView = deprecation.ViewFor(5)
if config.deprecateLibQuestieDBGlobal and type(CreateFrame) == "function" then
  _G.LibQuestieDB = setmetatable({}, proxyMeta)
else
  _G.LibQuestieDB = globalView
end

return LibQuestieDB
