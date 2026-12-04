// Turns what the game said each quest needs (Features/Quests/Observed.lua, kept per account in
// TauracleAccountSettings.global._observedQuests) into data/observed/quests.json, keyed by quest id in id order.
// Quests already in the file stay; a quest in both keeps the record seen last. The same input gives the same bytes.
// Usage: node tools/observed.mjs --character Turok
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig, repoRoot } from './config.mjs';
import { savePath } from './journal.mjs';
import { readGlobals } from './lua.mjs';

/** <wtf>/Account/<account>/SavedVariables/Tauracle.lua of the account the character is on, or null. */
export function accountSaveFor(wtfDir, character) {
  const characterSave = savePath(wtfDir, character);
  if (!characterSave) return null;
  // <account>/<realm>/<Character-Realm>/SavedVariables/Tauracle.lua
  const account = dirname(dirname(dirname(dirname(characterSave))));
  const file = join(account, 'SavedVariables', 'Tauracle.lua');
  return existsSync(file) ? file : null;
}

const list = (value) => (Array.isArray(value) ? value : Object.values(value ?? {}));

/** One record in the file's shape, its keys in a fixed order. */
function normalize(record) {
  const poi = record.poi;
  return {
    questId: record.questId,
    objectives: list(record.objectives).map((o) => ({ type: o.type ?? null, text: o.text ?? '', numRequired: o.numRequired ?? 0 })),
    poi: poi ? { uiMapId: poi.uiMapId, x: poi.x, y: poi.y } : null,
    seenAt: record.seenAt ?? 0,
  };
}

/** The records in one account save, normalized. */
export async function readObserved(file) {
  const { TauracleAccountSettings } = await readGlobals(readFileSync(file, 'utf8'), ['TauracleAccountSettings']);
  return list(TauracleAccountSettings?.global?._observedQuests)
    .filter((r) => r && Number.isInteger(r.questId))
    .map(normalize);
}

/** `existing` (keyed by quest id) with `records` merged in, the later seenAt winning; keys in id order. */
export function mergeObserved(existing, records) {
  const byId = new Map(Object.values(existing ?? {}).map((r) => [r.questId, normalize(r)]));
  for (const r of records) {
    const old = byId.get(r.questId);
    if (!old || r.seenAt >= old.seenAt) byId.set(r.questId, r);
  }
  const out = {};
  for (const id of [...byId.keys()].sort((a, b) => a - b)) out[id] = byId.get(id);
  return out;
}

/** Reads the character's account save and writes `outFile`; returns { quests in the file, read from the save }. */
export async function writeObserved({ wtfDir, character, outFile }) {
  const file = accountSaveFor(wtfDir, character);
  if (!file) throw new Error(`no Tauracle save file for ${character} under ${wtfDir}: log in with Tauracle enabled, then /reload`);
  const records = await readObserved(file);
  const existing = existsSync(outFile) ? JSON.parse(readFileSync(outFile, 'utf8')) : {};
  const merged = mergeObserved(existing, records);
  mkdirSync(dirname(outFile), { recursive: true });
  writeFileSync(`${outFile}.tmp`, `${JSON.stringify(merged, null, 2)}\n`);
  renameSync(`${outFile}.tmp`, outFile);
  return { quests: Object.keys(merged).length, read: records.length };
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: 'string' } } });
  if (!values.character) throw new Error('--character is required');
  const outFile = join(repoRoot, 'data', 'observed', 'quests.json');
  const { quests, read } = await writeObserved({ wtfDir: join(loadConfig().wowRoot, 'WTF'), character: values.character, outFile });
  console.log(`read=${read} quests=${quests} file=${outFile}`);
}
