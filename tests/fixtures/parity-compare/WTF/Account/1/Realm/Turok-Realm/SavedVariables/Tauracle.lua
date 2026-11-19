-- synthetic

TauracleJournal = {
["version"] = 1,
["entries"] = {
{
["time"] = 100,
["kind"] = "pawn-compare",
["subject"] = "item:1",
["data"] = {
["status"] = "compared",
["scale"] = "\"Classic\":DRUID2",
["tauracle"] = false,
["pawn"] = true,
["agree"] = false,
},
},
{
["time"] = 101,
["kind"] = "item-verdict",
["subject"] = "item:1",
["data"] = {
["isUpgrade"] = true,
},
},
{
["time"] = 102,
["kind"] = "pawn-compare",
["subject"] = "item:1",
["data"] = {
["status"] = "compared",
["scale"] = "\"Classic\":DRUID2",
["tauracle"] = true,
["pawn"] = true,
["agree"] = true,
},
},
{
["time"] = 98,
["kind"] = "item-stats",
["subject"] = "item:2",
["data"] = {
["stats"] = {
["ITEM_MOD_AGILITY_SHORT"] = 1,
},
},
},
{
["time"] = 99,
["kind"] = "item-stats",
["subject"] = "item:2",
["data"] = {
["stats"] = {
["ITEM_MOD_STAMINA_SHORT"] = 3,
["ITEM_MOD_AGILITY_SHORT"] = 5,
},
["scored"] = {
["ITEM_MOD_STAMINA_SHORT"] = 3,
["ITEM_MOD_AGILITY_SHORT"] = 5,
["ITEM_MOD_ATTACK_POWER_SHORT"] = 14,
["DPS"] = 7.4666666667,
},
},
},
{
["time"] = 103,
["kind"] = "pawn-compare",
["subject"] = "item:2",
["data"] = {
["status"] = "compared",
["scale"] = "\"Classic\":DRUID2",
["tauracle"] = true,
["tauracleScore"] = 12,
["pawn"] = false,
["pawnValue"] = 11,
["agree"] = false,
},
},
{
["time"] = 104,
["kind"] = "pawn-compare",
["subject"] = "item:3",
["data"] = {
["status"] = "skipped",
["reason"] = "pawn-not-ready",
["tauracle"] = false,
},
},
},
}
