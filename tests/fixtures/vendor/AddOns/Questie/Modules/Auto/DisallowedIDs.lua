-- synthetic
local AutoQuesting = QuestieLoader:ImportModule("AutoQuesting")
local _AutoQuesting = AutoQuesting.private

_AutoQuesting.disallowedNPCs = {
    [15176] = true,
}

_AutoQuesting.disallowedQuests = {
    accept = {
        [155] = true,
    },
    turnIn = {
        [7810] = true,
        [7811] = true,
    },
}
