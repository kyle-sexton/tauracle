// Prints a character's latest gear snapshot (saved on /reload or logout) for Claude to answer
// "what should I wear" from. Usage: node tools/ask.mjs --character Turok
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig } from './config.mjs';
import { readJournal } from './journal.mjs';

const SLOT = { 1: 'Head', 2: 'Neck', 3: 'Shoulder', 4: 'Shirt', 5: 'Chest', 6: 'Waist', 7: 'Legs', 8: 'Feet', 9: 'Wrist', 10: 'Hands',
  11: 'Finger 1', 12: 'Finger 2', 13: 'Trinket 1', 14: 'Trinket 2', 15: 'Back', 16: 'Main hand', 17: 'Off hand', 18: 'Relic', 19: 'Tabard' };

// "|cff...|Hitem:1234:...|h[Name]|h|r" -> "Name (1234)"
export const describeLink = (link) => {
  const m = /\|Hitem:(\d+)[^|]*\|h\[([^\]]*)\]/.exec(link);
  return m ? `${m[2]} (${m[1]})` : link;
};

/** Lines describing the snapshot: level, scale, equipped by slot, then bags. */
export function describeSnapshot(entry) {
  const d = entry.data;
  const lines = [`${entry.subject} level=${d.level} class=${d.class} scale=${d.scale ?? 'none'}`, 'Equipped:'];
  for (const [slot, link] of Object.entries(d.equipped ?? {}).sort((a, b) => a[0] - b[0])) lines.push(`  ${SLOT[slot] ?? slot}: ${describeLink(link)}`);
  lines.push('Bags:');
  for (const link of d.bags ?? []) lines.push(`  ${describeLink(link)}`);
  return lines;
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { character: { type: 'string' } } });
  if (!values.character) throw new Error('--character is required');
  const snapshots = await readJournal(join(loadConfig().wowRoot, 'WTF'), values.character, { kind: 'snapshot' });
  if (!snapshots.length) throw new Error('no snapshot yet: /reload in game first');
  for (const line of describeSnapshot(snapshots.at(-1))) console.log(line);
}
