// Prints a character's quest log as Tauracle last saved it (TauracleCharacter.questLog, Features/Quests/Observed.lua;
// written by the game on /reload or logout), one quest per line, lowest level first.
// Usage: node tools/questlog.mjs --character Turok [--json] [--wtf <WTF folder>]
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig } from './config.mjs';
import { savePath } from './journal.mjs';
import { readGlobals } from './lua.mjs';

const list = (value) => (Array.isArray(value) ? value : Object.values(value ?? {}));

/** The saved quest log: { at, quests: [{ id, title, level, complete, failed, objectives: [{ text, done, have, need }] }] }. */
export async function readQuestLog(wtfDir, character) {
  const file = savePath(wtfDir, character);
  if (!file)
    throw new Error(
      `no Tauracle save file for ${character} under ${wtfDir}: log in with Tauracle enabled, then /reload`,
    );
  const { TauracleCharacter } = await readGlobals(readFileSync(file, 'utf8'), [
    'TauracleCharacter',
  ]);
  const log = TauracleCharacter?.questLog;
  if (!log) throw new Error(`no quest log saved for ${character} yet: /reload in game first`);
  return {
    at: log.at ?? null,
    quests: list(log.quests).map((q) => ({ ...q, objectives: list(q.objectives) })),
  };
}

/** The quests by level, then id. */
export function sortByLevel(quests) {
  return [...quests].sort((a, b) => (a.level ?? 0) - (b.level ?? 0) || a.id - b.id);
}

function summary(q) {
  if (q.failed) return 'failed';
  if (q.complete) return 'complete';
  if (!q.objectives.length) return 'no objectives';
  return q.objectives.map((o) => `${o.text} ${o.have}/${o.need}`).join(', ');
}

/** One line per quest: `<id> <title> [<level>] <progress or state>`. */
export function formatQuestLog(log) {
  return sortByLevel(log.quests).map((q) => `${q.id} ${q.title} [${q.level}] ${summary(q)}`);
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: { character: { type: 'string' }, json: { type: 'boolean' }, wtf: { type: 'string' } },
  });
  if (!values.character) throw new Error('--character is required');
  const log = await readQuestLog(values.wtf ?? join(loadConfig().wowRoot, 'WTF'), values.character);
  if (values.json)
    console.log(JSON.stringify({ at: log.at, quests: sortByLevel(log.quests) }, null, 2));
  else for (const line of formatQuestLog(log)) console.log(line);
}
