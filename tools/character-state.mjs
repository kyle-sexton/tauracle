import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig } from './config.mjs';
import { readTracking, requireSavePath } from './journal.mjs';
import { luaValues, readGlobals } from './lua.mjs';

const ids = (set) => [...set].sort((a, b) => a - b);
const keyIds = (table) => ids(Object.keys(table ?? {}).map(Number));

/** Quest ids RestedXP's tracking records as turned in, by the level the character was at: { [level]: [ids] }. */
export function rxpTurnIns(tracking) {
  const out = {};
  for (const profile of Object.values(tracking?.profiles ?? {})) {
    for (const [level, row] of Object.entries(profile.levels ?? {})) {
      for (const zone of Object.values(row.quests ?? {})) {
        for (const id of Object.keys(zone)) {
          out[level] ??= [];
          out[level].push(Number(id));
        }
      }
    }
  }
  for (const level of Object.keys(out)) out[level].sort((a, b) => a - b);
  return out;
}

const TURNED_IN = new Set(['turnin', 'complete', 'reward']);

/** Quest ids the Journal shows handed in: an automation turn-in, completion or reward click, or a quest-xp reading. */
export function journalTurnIns(entries) {
  const out = new Set();
  for (const e of entries) {
    if (e.kind === 'quest-xp' || (e.kind === 'auto' && TURNED_IN.has(e.data?.action))) {
      const id = Number(e.subject);
      if (Number.isInteger(id) && id > 0) out.add(id);
    }
  }
  return ids(out);
}

/**
 * Spell ids the saves show known: the spells on the action bars (combatSetup.barsAfter), the stances the macro branch
 * read (`<id>=<name>`), and each spell the trainer skip names as replacing one (`<old>><new>`).
 */
export function knownSpells(character, entries) {
  const out = new Set();
  for (const slot of luaValues(character?.combatSetup?.barsAfter))
    if (slot?.kind === 'spell' && slot.id) out.add(Number(slot.id));
  for (const e of entries) {
    if (e.kind === 'macro-branch')
      for (const m of String(e.data?.stances ?? '').matchAll(/(\d+)=/g)) out.add(Number(m[1]));
    if (e.kind === 'trainer-skip')
      for (const m of String(e.data?.spells ?? '').matchAll(/>(\d+)/g)) out.add(Number(m[1]));
  }
  return ids(out);
}

/** Spell pairs the trainer skip journalled: [[replaced, by]]. */
export function supersededSpells(entries) {
  const out = new Map();
  for (const e of entries.filter((x) => x.kind === 'trainer-skip')) {
    for (const m of String(e.data?.spells ?? '').matchAll(/(\d+)>(\d+)/g))
      out.set(Number(m[1]), Number(m[2]));
  }
  return [...out].sort((a, b) => a[0] - b[0]);
}

/** The last map point the Journal saw the character at: a route-step `at` ("<uiMapId>:<x>,<y>"). */
export function lastPosition(entries) {
  for (let i = entries.length - 1; i >= 0; i--) {
    const m = /^(\d+):([\d.]+),([\d.]+)$/.exec(
      entries[i].kind === 'route-step' ? (entries[i].data?.at ?? '') : '',
    );
    if (m) return { uiMapId: Number(m[1]), x: Number(m[2]), y: Number(m[3]) };
  }
  return null;
}

/** The character's route state from his Tauracle.lua and, beside it, RXPGuides.lua. */
export async function readCharacterState(wtfDir, character) {
  const file = requireSavePath(wtfDir, character);
  const { TauracleCharacter: c, TauracleJournal: j } = await readGlobals(
    readFileSync(file, 'utf8'),
    ['TauracleCharacter', 'TauracleJournal'],
  );
  const entries = luaValues(j?.entries);
  const tracking = await readTracking(file);
  const snap = c?.leveling?.snap ?? {};
  const route = c?.route ?? {};
  const levelUps = entries.filter((e) => e.kind === 'level-up');
  return {
    character,
    level: snap.level ?? null,
    xp: snap.xp ?? 0,
    max: snap.max ?? null,
    mode: c?.mode ?? null,
    log: luaValues(c?.questLog?.quests)
      .map((q) => ({
        id: q.id,
        title: q.title,
        level: q.level,
        complete: q.complete === true,
        objectives: luaValues(q.objectives).map((o) => ({
          have: o.have ?? 0,
          need: o.need ?? 1,
          done: o.done === true,
        })),
      }))
      .sort((a, b) => a.id - b.id),
    turnedIn: {
      rxp: rxpTurnIns(tracking),
      journal: journalTurnIns(entries),
      client: c?.questsDone ? luaValues(c.questsDone.ids) : null,
    },
    journalFromLevel: levelUps[0]?.data?.level ?? null,
    abandoned: keyIds(route.abandoned),
    red: keyIds(route.red),
    skipped: route.skipped ?? {},
    mark: route.mark?.standard ?? null,
    flights: { seen: true, known: c?.flights?.known ?? {}, at: c?.flights?.at ?? {} },
    spells: knownSpells(c, entries),
    superseded: supersededSpells(entries),
    at: lastPosition(entries),
  };
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: { character: { type: 'string' }, out: { type: 'string' }, wtf: { type: 'string' } },
  });
  if (!values.character) throw new Error('--character is required');
  const state = await readCharacterState(
    values.wtf ?? join(loadConfig().wowRoot, 'WTF'),
    values.character,
  );
  if (values.out) {
    const notice = `game-observation TauracleCharacter, TauracleJournal and RXPCTrackingData of ${values.character} in his SavedVariables, read by tools/character-state.mjs`;
    writeFileSync(values.out, `${JSON.stringify({ licence: notice, ...state }, null, 1)}\n`);
  } else console.log(JSON.stringify(state, null, 1));
}
