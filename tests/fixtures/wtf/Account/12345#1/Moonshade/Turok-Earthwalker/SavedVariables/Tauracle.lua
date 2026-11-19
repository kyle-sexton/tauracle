-- synthetic

TauracleJournal = {
["version"] = 1,
["entries"] = {
{
["time"] = 100,
["kind"] = "source-status",
["subject"] = "QuestieDB",
["data"] = {
["status"] = "up",
["detail"] = "quest:2 name=Sharptalon's Claw",
},
},
{
["time"] = 101,
["kind"] = "quest-pins",
["subject"] = "map:1438",
["data"] = {
["uiMapId"] = 1438,
["count"] = 12,
["sample"] = {
["id"] = 2,
["level"] = 30,
},
},
},
{
["time"] = 102,
["kind"] = "dump-quests",
["subject"] = "map:1438",
["data"] = {
["uiMapId"] = 1438,
["rows"] = {
{
["id"] = 2,
["name"] = "Sharptalon's Claw",
["level"] = 30,
["starts"] = {
{
["uiMapId"] = 1438,
["x"] = 0.5,
["y"] = 0.25,
},
},
},
},
},
},
},
}
TauracleCharacter = {
["boots"] = 3,
["boot"] = {
"Core\\Boot.lua",
"Core\\Facade.lua",
"missing:GatherNodes",
"skipped-event:LEARNED_SPELL_IN_TAB",
"events-wired",
"addon-loaded",
},
}
