import { readFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig } from "./config.mjs";
import { requireSavePath } from "./journal.mjs";
import { luaValues, readGlobals } from "./lua.mjs";
import { printLine } from "./print.mjs";

export async function readQuestLog(wtfDir, character) {
  const file = requireSavePath(wtfDir, character);
  const { TauracleCharacter } = await readGlobals(readFileSync(file, "utf8"), [
    "TauracleCharacter",
  ]);
  const log = TauracleCharacter?.questLog;
  if (!log) throw new Error(`no quest log saved for ${character} yet: /reload in game first`);
  return {
    at: log.at ?? null,
    quests: luaValues(log.quests).map((q) => ({ ...q, objectives: luaValues(q.objectives) })),
  };
}

function sortByLevel(quests) {
  return [...quests].sort((a, b) => (a.level ?? 0) - (b.level ?? 0) || a.id - b.id);
}

function summary(q) {
  if (q.failed) return "failed";
  if (q.complete) return "complete";
  if (!q.objectives.length) return "no objectives";
  return q.objectives.map((o) => `${o.text} ${o.have}/${o.need}`).join(", ");
}

export function formatQuestLog(log) {
  return sortByLevel(log.quests).map((q) => `${q.id} ${q.title} [${q.level}] ${summary(q)}`);
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: { character: { type: "string" }, json: { type: "boolean" }, wtf: { type: "string" } },
  });
  if (!values.character) throw new Error("--character is required");
  const log = await readQuestLog(values.wtf ?? join(loadConfig().wowRoot, "WTF"), values.character);
  if (values.json)
    printLine(JSON.stringify({ at: log.at, quests: sortByLevel(log.quests) }, null, 2));
  else for (const line of formatQuestLog(log)) printLine(line);
}
