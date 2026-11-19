-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...

local QuestSpells = {
    DRUID = {
        [5487] = { -- Bear Form
            { races = {4}, level = 10, area = 1657, quests = {6001} },
            { races = {6}, level = 10, area = 1638, quests = {6002} },
        },
    },
}

wt.QuestSpells = QuestSpells
