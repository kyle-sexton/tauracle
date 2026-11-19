// Turns /taur dump quests entries from the Journal into test fixtures: tests/fixtures/questiedb/<uiMapId>.json.
// Usage: node tools/snapshot.mjs --character Turok
//        node tools/snapshot.mjs --all   (with the game closed: the account-wide TauracleDump from
//          /taur dump quests all into data/quests/<uiMapId>.json, then acknowledges it so the addon clears it)
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig, refuseWhileGameRuns, repoRoot } from './config.mjs';
import { readJournal } from './journal.mjs';
import { readGlobals } from './lua.mjs';

/** Writes the newest dump per map into `outDir`; returns the file names written. */
export function writeSnapshots(dumpEntries, outDir) {
  const byMap = new Map();
  for (const e of dumpEntries) byMap.set(e.data.uiMapId, e.data.rows);
  mkdirSync(outDir, { recursive: true });
  const written = [];
  for (const [uiMapId, rows] of byMap) {
    const name = `${uiMapId}.json`;
    writeFileSync(join(outDir, name), `${JSON.stringify(rows, null, 2)}\n`);
    written.push(name);
  }
  return written.sort();
}

/** <wtf>/Account/<account>/SavedVariables/Tauracle.lua (the account-wide save, TauracleDump), or null. */
export function accountSavePath(wtfDir) {
  const accounts = join(wtfDir, 'Account');
  if (!existsSync(accounts)) return null;
  for (const account of readdirSync(accounts)) {
    const file = join(accounts, account, 'SavedVariables', 'Tauracle.lua');
    if (existsSync(file)) return file;
  }
  return null;
}

export async function readDump(file) {
  const { TauracleDump } = await readGlobals(readFileSync(file, 'utf8'), ['TauracleDump']);
  return TauracleDump;
}

/**
 * data/quests/<uiMapId>.json per dumped map: { uiMapId, quests, npcs }, each NPC with only its points on that map.
 * Returns the file names written. Refuses a dump that has not finished.
 */
export function writeQuestData(dump, outDir) {
  if (dump?.state !== 'done') throw new Error(`the quest dump is not finished (state=${dump?.state}): wait for "Tauracle: dump done", then /reload`);
  mkdirSync(outDir, { recursive: true });
  const written = [];
  for (const [uiMapId, entry] of Object.entries(dump.maps ?? {})) {
    const id = Number(uiMapId);
    const quests = (entry.quests ?? []).map((q) => dump.quests[q]).filter(Boolean);
    const npcs = (entry.npcs ?? []).map((n) => dump.npcs[n]).filter(Boolean)
      .map((n) => ({ ...n, points: (n.points ?? []).filter((p) => p.uiMapId === id) }));
    const name = `${id}.json`;
    writeFileSync(join(outDir, name), `${JSON.stringify({ uiMapId: id, quests, npcs })}\n`);
    written.push(name);
  }
  return written.sort((a, b) => parseInt(a, 10) - parseInt(b, 10));
}

/** Replaces the dump in the save file with an acknowledgement; the addon clears it at the next login. */
export function acknowledgeDump(file) {
  writeFileSync(`${file}.tmp`, 'TauracleDump = {\n\t["schema"] = 1,\n\t["ack"] = true,\n}\n');
  renameSync(`${file}.tmp`, file);
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: 'string' }, all: { type: 'boolean' } } });
  const wtf = join(loadConfig().wowRoot, 'WTF');
  if (values.all) {
    const file = accountSavePath(wtf);
    if (!file) throw new Error(`no account-wide Tauracle save under ${wtf}: run /taur dump quests all in game, then /reload`);
    refuseWhileGameRuns('write the quest data and acknowledge the dump');
    const dump = await readDump(file);
    const written = writeQuestData(dump, join(repoRoot, 'data', 'quests'));
    acknowledgeDump(file);
    console.log(`maps=${written.length} quests=${Object.keys(dump.quests ?? {}).length} npcs=${Object.keys(dump.npcs ?? {}).length} acknowledged=${file}`);
  } else {
    if (!values.character) throw new Error('--character or --all is required');
    const entries = await readJournal(wtf, values.character, { kind: 'dump-quests' });
    for (const name of writeSnapshots(entries, join(repoRoot, 'tests', 'fixtures', 'questiedb'))) console.log(name);
  }
}
