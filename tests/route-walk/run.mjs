import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { globalAsJson } from '../../tools/lua.mjs';
import { XP_TO_LEVEL } from '../../tools/route-bench.mjs';
import { harness, missing, toLua } from '../route-stops/harness.mjs';

export { missing };

const root = join(import.meta.dirname, '..', '..');
export const TUROK = join(root, 'tests/fixtures/route/turok-28-state.json');

/** The quests the state records turned in: the game's own list where the save holds it, else RestedXP's tracking and the Journal. */
export const recordedDone = (state) =>
  [
    ...new Set(
      state.turnedIn.client ?? [
        ...Object.values(state.turnedIn.rxp).flat(),
        ...state.turnedIn.journal,
      ],
    ),
  ].sort((a, b) => a - b);

/** The highest level RestedXP's tracking records a turn-in at. */
export const lastTracked = (state) => Math.max(0, ...Object.keys(state.turnedIn.rxp).map(Number));

/**
 * Walks from `state` to level `to`: { steps, inferred }. `steps` holds each shown step (walk.lua's row); `inferred` the
 * quests counted done only because RestedXP's chain turns them in before the saved mark (`doneBeforeMark`), from the guides
 * whose levels fall in the gap between RestedXP's last tracked level and the Journal's first (`lastTracked`). `after`, Lua run once
 * the walk ends, returns `after` from its global `__after`.
 */
export async function walk(
  state,
  {
    to = 40,
    limit = 3000,
    doneBeforeMark = !state.turnedIn.client,
    race = 'Tauren',
    cls = 'DRUID',
    faction = 'Horde',
    after,
  } = {},
) {
  const h = await harness();
  try {
    h.lua.global.set('__src', readFileSync(join(import.meta.dirname, 'walk.lua'), 'utf8'));
    await h.lua.doString('assert(load(__src, "@tests/route-walk/walk.lua"))(); __src = nil');
    const spec = {
      level: state.level,
      xp: state.xp,
      to,
      limit,
      need: Object.fromEntries(XP_TO_LEVEL.map((v, i) => [i, v])),
      done: recordedDone(state),
      log: state.log.map((q) => ({ id: q.id, complete: q.complete, objectives: q.objectives })),
      abandoned: state.abandoned,
      red: state.red,
      skipped: state.skipped,
      mark: state.mark,
      flights: state.flights,
      spells: state.spells,
      at: state.at,
      mode: state.mode,
      doneBeforeMark,
      race,
      class: cls,
      faction,
      inferFrom: lastTracked(state),
      inferTo: state.journalFromLevel ?? state.level,
    };
    await h.lua.doString(`__walked = __walk(${toLua(spec)})`);
    const out = await globalAsJson(h.lua, '__walked');
    const list = (v) => (Array.isArray(v) ? v : Object.values(v ?? {}));
    if (after) await h.lua.doString(after);
    return {
      steps: list(out.steps),
      inferred: list(out.inferred),
      after: after ? await globalAsJson(h.lua, '__after') : undefined,
    };
  } finally {
    h.close();
  }
}

const pt = (p) => (p ? `${p.uiMapId}:${(p.x * 100).toFixed(1)},${(p.y * 100).toFixed(1)}` : '-');

export function formatStep(s, i) {
  if (s.ended) return `${i + 1}. route ended at ${s.level}`;
  if (s.error) return `${i + 1}. error at ${s.level}: ${s.error}`;
  const quest = s.questId
    ? ` ${s.kind} ${s.questId} ${s.questName ?? '?'} [${s.questLevel ?? '?'}]`
    : s.kind
      ? ` ${s.kind}${s.location ? ` ${s.location}` : ''}`
      : '';
  const arrow = s.aim ? `${s.aim.name ?? 'point'} @${pt(s.aim)}` : `pin @${pt(s.pin)}`;
  return `${i + 1}. L${s.level} ${s.id}${s.inserted ? ' (inserted)' : ''}:${quest} | ${s.zone ?? '?'} | arrow ${arrow} | ${s.plan?.kind ?? '-'}${s.plan?.to ? ` to ${s.plan.to}` : ''} | ${Math.round(s.yards ?? 0)} yd | ${s.text}`;
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      state: { type: 'string' },
      to: { type: 'string' },
      show: { type: 'string' },
      json: { type: 'string' },
    },
  });
  const state = JSON.parse(readFileSync(values.state ?? TUROK, 'utf8'));
  const { steps, inferred } = await walk(state, { to: Number(values.to ?? 40) });
  if (values.json) writeFileSync(values.json, JSON.stringify({ steps, inferred }, null, 1));
  console.log(
    `done recorded ${recordedDone(state).length}, inferred before the mark ${inferred.length}; ${steps.length} steps; last level ${steps.at(-1)?.level}`,
  );
  for (const [i, s] of steps.slice(0, Number(values.show ?? 15)).entries())
    console.log(formatStep(s, i));
}
