-- synthetic
local ContentPhases = QuestieLoader:ImportModule("ContentPhases")
local byPhase = { [1] = {}, [2] = { [7490] = true }, [3] = { [6804] = true } }
function ContentPhases.BlacklistForeverQuestsByPhase(quests, current)
    for phase, ids in pairs(byPhase) do
        if phase > current then for id in pairs(ids) do quests[id] = true end end
    end
    return quests
end
