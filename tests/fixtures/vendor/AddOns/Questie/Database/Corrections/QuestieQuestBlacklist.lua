-- synthetic
local QuestieQuestBlacklist = QuestieLoader:CreateModule("QuestieQuestBlacklist")
local ContentPhases = QuestieLoader:ImportModule("ContentPhases")
local Expansions = QuestieLoader:ImportModule("Expansions")

local HIDE_ON_MAP = "HIDE_ON_MAP"

function QuestieQuestBlacklist:Load()
    local questsToBlacklist = {
        [7462] = true, -- a duplicate
        [1365] = Expansions.Current >= Expansions.Cata, -- gone only from Cataclysm on
        [1374] = Expansions.Current >= Expansions.Cata or Questie.IsForever, -- replaced on Forever
        [13144] = false, -- shown
        [78124] = HIDE_ON_MAP, -- in the game, but no map pin
        [78132] = not Questie.IsSoD, -- a Season of Discovery quest
    }
    if Questie.IsSoD then
        questsToBlacklist = ContentPhases.BlacklistSoDQuestsByPhase(questsToBlacklist, ContentPhases.activePhases.SoD)
    elseif Questie.IsForever then
        questsToBlacklist = ContentPhases.BlacklistForeverQuestsByPhase(questsToBlacklist, ContentPhases.activePhases.Forever)
    end
    if not ContentPhases.IsInvasionActiveForCurrentFlavor() then questsToBlacklist[9085] = true end
    return questsToBlacklist
end
