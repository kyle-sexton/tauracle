import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig, repoRoot } from "./config.mjs";
import { requireSavePath, savePath } from "./journal.mjs";
import { luaValues, readGlobals } from "./lua.mjs";
import { printLine } from "./print.mjs";

export function accountSaveFor(wtfDir, character) {
  const characterSave = savePath(wtfDir, character);
  if (!characterSave) return null;
  const account = dirname(dirname(dirname(dirname(characterSave))));
  const file = join(account, "SavedVariables", "Tauracle.lua");
  return existsSync(file) ? file : null;
}

function normalize(record) {
  const poi = record.poi;
  return {
    questId: record.questId,
    objectives: luaValues(record.objectives).map((o) => ({
      type: o.type ?? null,
      text: o.text ?? "",
      numRequired: o.numRequired ?? 0,
    })),
    poi: poi ? { uiMapId: poi.uiMapId, x: poi.x, y: poi.y } : null,
    seenAt: record.seenAt ?? 0,
  };
}

async function readObserved(file) {
  const { TauracleAccountSettings } = await readGlobals(readFileSync(file, "utf8"), [
    "TauracleAccountSettings",
  ]);
  return luaValues(TauracleAccountSettings?.global?._observedQuests)
    .filter((r) => r && Number.isInteger(r.questId))
    .map(normalize);
}

function mergeObserved(existing, records) {
  const byId = new Map(Object.values(existing ?? {}).map((r) => [r.questId, normalize(r)]));
  for (const r of records) {
    const old = byId.get(r.questId);
    if (!old || r.seenAt >= old.seenAt) byId.set(r.questId, r);
  }
  const out = {};
  for (const id of [...byId.keys()].sort((a, b) => a - b)) out[id] = byId.get(id);
  return out;
}

export async function writeObserved({ wtfDir, character, outFile }) {
  const file = requireSavePath(wtfDir, character, accountSaveFor);
  const records = await readObserved(file);
  const existing = existsSync(outFile) ? JSON.parse(readFileSync(outFile, "utf8")) : {};
  const merged = mergeObserved(existing, records);
  mkdirSync(dirname(outFile), { recursive: true });
  writeFileSync(`${outFile}.tmp`, `${JSON.stringify(merged, null, 2)}\n`);
  renameSync(`${outFile}.tmp`, outFile);
  return { quests: Object.keys(merged).length, read: records.length };
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: "string" } } });
  if (!values.character) throw new Error("--character is required");
  const outFile = join(repoRoot, "data", "observed", "quests.json");
  const { quests, read } = await writeObserved({
    wtfDir: join(loadConfig().wowRoot, "WTF"),
    character: values.character,
    outFile,
  });
  printLine(`read=${read} quests=${quests} file=${outFile}`);
}
