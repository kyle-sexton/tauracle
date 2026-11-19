// Reads a character's Tauracle Journal from the game's SavedVariables (written on /reload or logout).
// Usage: node tools/journal.mjs --character Turok [--kind quest-pins] [--last]
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig } from './config.mjs';
import { readGlobals } from './lua.mjs';

/** Path of <wtf>/Account/<account>/<realm>/<Character-Realm>/SavedVariables/Tauracle.lua, or null. */
export function savePath(wtfDir, character) {
  const accounts = join(wtfDir, 'Account');
  if (!existsSync(accounts)) return null;
  for (const account of readdirSync(accounts)) {
    for (const realm of safeDirs(join(accounts, account))) {
      for (const folder of safeDirs(join(accounts, account, realm))) {
        if (folder.split('-')[0].toLowerCase() !== character.toLowerCase()) continue;
        const file = join(accounts, account, realm, folder, 'SavedVariables', 'Tauracle.lua');
        if (existsSync(file)) return file;
      }
    }
  }
  return null;
}

function safeDirs(dir) {
  try {
    return readdirSync(dir, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name);
  } catch {
    return [];
  }
}

/** The character's Journal entries, oldest first, optionally only those of one kind. */
export async function readJournal(wtfDir, character, { kind } = {}) {
  const file = savePath(wtfDir, character);
  if (!file) throw new Error(`no Tauracle save file for ${character} under ${wtfDir}: log in with Tauracle enabled, then /reload`);
  const { TauracleJournal } = await readGlobals(readFileSync(file, 'utf8'), ['TauracleJournal']);
  const entries = TauracleJournal?.entries ?? [];
  return kind ? entries.filter((e) => e.kind === kind) : entries;
}

function flatten(value, prefix, out) {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    for (const [k, v] of Object.entries(value)) flatten(v, prefix ? `${prefix}.${k}` : k, out);
  } else {
    out.push(`${prefix}=${Array.isArray(value) ? `[${value.length}]` : value}`);
  }
  return out;
}

/** One line: kind, subject, then data as sorted key=value pairs. */
export function formatEntry(entry) {
  return [entry.kind, entry.subject, ...flatten(entry.data ?? {}, '', []).sort()].join(' ');
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: 'string' }, kind: { type: 'string' }, last: { type: 'boolean' } } });
  if (!values.character) throw new Error('--character is required');
  const entries = await readJournal(join(loadConfig().wowRoot, 'WTF'), values.character, values);
  const shown = values.last ? entries.slice(-1) : entries;
  for (const e of shown) console.log(formatEntry(e));
  process.exitCode = shown.length ? 0 : 1;
}
