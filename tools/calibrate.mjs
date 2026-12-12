import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, loadConfig, repoRoot } from './config.mjs';
import { savePath } from './journal.mjs';
import { createEngine, readGlobals } from './lua.mjs';
import { defaultFrames } from './route-audit.mjs';

export const KILL_CHAIN_SECONDS = 180;
export const MIN_YARDS = 150;
export const MAX_PAIR_SECONDS = 600;

const median = (list) => {
  const s = [...list].sort((a, b) => a - b);
  return s.length ? s[Math.floor(s.length / 2)] : null;
};

export function flights(entries) {
  const rows = entries.filter((e) => e.kind === 'flight' && Number.isFinite(e.data?.took) && Number.isFinite(e.data?.expected));
  return { n: rows.length, meanError: rows.length ? rows.reduce((n, e) => n + Math.abs(e.data.took - e.data.expected), 0) / rows.length : null,
    rows: rows.map((e) => ({ from: e.data.from, to: e.subject, expected: e.data.expected, took: e.data.took })) };
}

export function questXp(entries) {
  const rows = entries.filter((e) => e.kind === 'quest-xp' && Number.isFinite(e.data?.actual));
  return { n: rows.length, exact: rows.filter((e) => e.data.actual === e.data.predicted).length };
}

/** Straight-line yards a second between consecutive logged player positions, outside every logged flight. */
export function moves(entries, frames) {
  const flown = entries.filter((e) => e.kind === 'flight').map((e) => [e.time - (e.data?.took ?? 0) - 30, e.time]);
  const points = [];
  for (const e of entries) {
    const m = typeof e.data?.at === 'string' && /^(\d+):([\d.]+),([\d.]+)$/.exec(e.data.at);
    const w = m && (Number(m[2]) || Number(m[3])) && frames.toWorld(Number(m[1]), Number(m[2]), Number(m[3]));
    if (w) points.push({ time: e.time, w });
  }
  const out = [];
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 1], b = points[i], seconds = b.time - a.time;
    if (a.w.inst !== b.w.inst || seconds <= 0 || seconds > MAX_PAIR_SECONDS) continue;
    if (flown.some(([s, t]) => t >= a.time && s <= b.time)) continue;
    const yards = Math.hypot(a.w.x - b.w.x, a.w.y - b.w.y);
    if (yards >= MIN_YARDS) out.push({ yards: Math.round(yards), seconds, speed: yards / seconds });
  }
  return out;
}

/** Kill lines: experience without the rested bonus against Fill.MobXp at the store's level range, and seconds between chained kills. */
export function kills(entries, { mobXp, mobLevels }) {
  const rows = entries.filter((e) => e.kind === 'kill-xp' && Number.isFinite(e.data?.xp));
  const ratios = [];
  for (const e of rows) {
    const levels = mobLevels(e.subject);
    const model = levels && e.data.level && levels.map((l) => mobXp(l, e.data.level)).filter((x) => x > 0);
    if (model?.length) ratios.push((e.data.xp - (e.data.rested ?? 0)) / (model.reduce((n, x) => n + x, 0) / model.length));
  }
  const gaps = [];
  for (let i = 1; i < rows.length; i++) {
    const gap = rows[i].time - rows[i - 1].time;
    if (gap > 0 && gap <= KILL_CHAIN_SECONDS) gaps.push(gap);
  }
  return { n: rows.length, xpRatio: { n: ratios.length, median: median(ratios) }, chainedSeconds: { n: gaps.length, median: median(gaps) } };
}

export function mobLevelsByName(store = join(repoRoot, 'data', 'forever', 'store')) {
  const file = join(store, 'npc.jsonl');
  const byName = new Map();
  if (!existsSync(file)) return () => null;
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    if (!line) continue;
    const { fields: f } = JSON.parse(line);
    if (!f?.name || !Number.isFinite(f.level)) continue;
    const lo = Number.isFinite(f.minLevel) ? f.minLevel : f.level;
    const list = byName.get(f.name) ?? [];
    for (let l = lo; l <= f.level; l++) list.push(l);
    byName.set(f.name, list);
  }
  return (name) => byName.get(name) ?? null;
}

export async function fillMobXp(addons = addonRoot) {
  const lua = await createEngine();
  lua.global.set('__src', readFileSync(join(addons, 'Tauracle', 'Features', 'Route', 'Fill.lua'), 'utf8'));
  await lua.doString('__ns = { Boot = { Step = function() end } }; assert(load(__src))("Tauracle", __ns)');
  const fn = lua.global.get('__ns').RouteFill.MobXp;
  return (mobLevel, level) => fn(mobLevel, level);
}

async function main() {
  const { values } = parseArgs({ options: { character: { type: 'string' }, out: { type: 'string' } } });
  if (!values.character) throw new Error('--character is required');
  const file = savePath(join(loadConfig().wowRoot, 'WTF'), values.character);
  if (!file) throw new Error(`no Tauracle save for ${values.character}`);
  const { TauracleJournal: j, TauracleCharacter: c } = await readGlobals(readFileSync(file, 'utf8'), ['TauracleJournal', 'TauracleCharacter']);
  const entries = j?.entries ?? [];
  const walked = moves(entries, defaultFrames());
  const result = {
    character: values.character, entries: entries.length,
    flights: flights(entries), questXp: questXp(entries),
    moves: { n: walked.length, median: median(walked.map((m) => m.speed)), rows: walked },
    kills: kills(entries, { mobXp: await fillMobXp(), mobLevels: mobLevelsByName() }),
    levels: c?.leveling?.levels ?? {},
  };
  const outDir = values.out ?? join(repoRoot, '.work', 'calibrate');
  mkdirSync(outDir, { recursive: true });
  writeFileSync(join(outDir, `${values.character}.json`), JSON.stringify(result, null, 1));
  const f1 = (v) => (v == null ? '-' : v.toFixed(1));
  console.log(`flights n=${result.flights.n} mean |took-expected|=${f1(result.flights.meanError)} s`);
  console.log(`quest xp n=${result.questXp.n} exact=${result.questXp.exact}`);
  console.log(`moves n=${walked.length} straight-line yd/s median=${f1(result.moves.median)} (lower bound on run speed; an unlogged flight or mount reads faster)`);
  console.log(`kills n=${result.kills.n} xp/Fill.MobXp n=${result.kills.xpRatio.n} median=${f1(result.kills.xpRatio.median)}; chained kill seconds n=${result.kills.chainedSeconds.n} median=${f1(result.kills.chainedSeconds.median)}`);
}

if (import.meta.main) await main();
