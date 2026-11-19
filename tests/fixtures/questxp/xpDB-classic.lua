-- licence: GPL-3.0 QuestieDB, cut down to the lines tools/vendor.mjs and tools/route.mjs read
-- A small QuestXP table in the shape of QuestieDB's support/Forever/QuestXP/xpDB-classic.lua.
---@type QuestXP
local QuestXP = QuestieLoader:ImportModule("QuestXP");

QuestXP.db = {
  [101] = {12, 875},
  [102] = {13, 950},
  [105] = {12, 600},
  [107] = {12, 600},
  [110] = {11, 400},
  [115] = {12, 0},
  [116] = {16, 1200},
}
