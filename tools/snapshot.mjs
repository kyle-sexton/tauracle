// Turns /taur dump quests entries from the Journal into test fixtures: tests/fixtures/questiedb/<uiMapId>.json.
// Usage: node tools/snapshot.mjs --character Turok
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig, repoRoot } from './config.mjs';
import { readJournal } from './journal.mjs';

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

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: 'string' } } });
  if (!values.character) throw new Error('--character is required');
  const entries = await readJournal(join(loadConfig().wowRoot, 'WTF'), values.character, { kind: 'dump-quests' });
  for (const name of writeSnapshots(entries, join(repoRoot, 'tests', 'fixtures', 'questiedb'))) console.log(name);
}
