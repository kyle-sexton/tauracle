local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

ZoneDB.private.areaIdToUiMapIdOverride = [[return {
    [0] = 0, -- fail-safe
    [12] = 1453, -- override wins
}]]

ZoneDB.private.areaIdToUiMapId = [[return {
    [1] = 1426, -- Dun Morogh
    [12] = 1429, -- Elwynn Forest
    [141] = 1438, -- Teldrassil
}]]
