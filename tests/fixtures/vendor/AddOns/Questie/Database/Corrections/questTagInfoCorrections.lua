-- synthetic
local _QuestieDB = QuestieLoader:ImportModule("QuestieDB").private
local Expansions = QuestieLoader:ImportModule("Expansions")
local l10n = QuestieLoader:ImportModule("l10n")

function _QuestieDB.InitializeQuestTagInfoCorrections()
    _QuestieDB.questTagCorrections = {
        [17] = Expansions.Current == Expansions.Era and {81, l10n("Dungeon")} or nil,
        [19] = {1, l10n("Elite")},
        [155] = Expansions.Current >= Expansions.Tbc and {1, l10n("Elite")} or nil,
    }
end
