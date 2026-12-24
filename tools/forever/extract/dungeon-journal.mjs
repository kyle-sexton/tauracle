import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { readGlobals } from "../../lua.mjs";
import { luaList, spotOf, tocMetadata } from "./lib.mjs";

export const SOURCE = "dungeon-journal";

const SIDES = Object.freeze({ Alliance: "A", Horde: "H", Both: "AH" });
const FILES = Object.freeze(["Dungeons.lua", "QuestMaps.lua"]);
/** Any constant the data files read is an empty string: only ids, levels and places are kept. */
const STUB =
  'local blank = setmetatable({}, { __index = function() return "" end })\nForeverDungeonJournal_NS = { Constants = blank }\n';

/** The journal's dungeon quests and quest start places as quest records: name, level, minLevel, faction, extra.startAt. */
export function questRecords(dungeons, places) {
  const byId = new Map();
  const at = (id) => byId.get(id) ?? byId.set(id, {}).get(id);
  for (const dungeon of Object.values(dungeons ?? {})) {
    for (const q of luaList(dungeon?.quests)) {
      if (!Number.isInteger(q?.id)) continue;
      Object.assign(at(q.id), {
        name: q.name,
        level: q.level > 0 ? q.level : undefined,
        minLevel: q.requires > 0 ? q.requires : undefined,
        faction: SIDES[q.faction],
      });
    }
  }
  for (const [id, p] of Object.entries(places ?? {})) {
    if (!/^\d+$/.test(id) || !(p?.mapID > 0) || !(p.x > 0)) continue;
    at(Number(id)).extra = { startAt: [spotOf(p.mapID, p.x, p.y)] };
  }
  return [...byId].map(([id, fields]) => ({ id, fields }));
}

/** { build, byType } for ForeverDungeonJournal under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, "ForeverDungeonJournal");
  const files = FILES.map((f) => join(root, "Data", f)).filter((f) => existsSync(f));
  if (!files.length) return { build: null, byType: {} };
  const toc = join(root, "ForeverDungeonJournal.toc");
  const build = existsSync(toc)
    ? (tocMetadata(readFileSync(toc, "utf8")).get("Version") ?? null)
    : null;
  const chunks = files.map(
    (f) =>
      `(function(...)\n${readFileSync(f, "utf8").replace(/^\uFEFF/, "")}\nend)("ForeverDungeonJournal", ForeverDungeonJournal_NS)`,
  );
  const { __db, __maps } = await readGlobals(
    `${STUB}${chunks.join(";\n")}\n__db = ForeverDungeonJournal_NS.DB or {}\n__maps = ForeverDungeonJournal_NS.QUEST_START_MAPS or {}`,
    ["__db", "__maps"],
  );
  return { build, byType: { quest: questRecords(__db, __maps) } };
}
