-- synthetic
local ContentPhases = QuestieLoader:CreateModule("ContentPhases")
ContentPhases.activePhases = { SoD = 7, Forever = 2 }
function ContentPhases.IsInvasionActiveForCurrentFlavor() return not Questie.IsForever end
