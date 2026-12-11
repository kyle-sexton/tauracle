import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from './config.mjs';
import { globalAsJson } from './lua.mjs';
import { auditFaction, defaultFrames, toLua } from './route-audit.mjs';
import { MODEL } from './route-model.mjs';

export const XP_TO_LEVEL = [0, 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000, 17700,
  19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800, 67100, 71600,
  76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500, 153900, 160400, 167100,
  173900, 180800, 187900, 195000, 202300, 209800];

export { MODEL } from './route-model.mjs';

const modelLua = () => toLua({ objectiveCap: MODEL.objectiveCap.value, learnYards: MODEL.learnYards.value, crossingSeconds: MODEL.crossingSeconds.value, talkSeconds: MODEL.talkSeconds.value, stopYards: MODEL.stopYards.value });

export const STARTS = {
  Horde: [['Orc', 'WARRIOR'], ['Troll', 'WARRIOR'], ['Tauren', 'DRUID'], ['Scourge', 'WARRIOR'], ['Skyborne', 'WARRIOR']],
  Alliance: [['Human', 'WARRIOR'], ['Dwarf', 'WARRIOR'], ['Gnome', 'WARRIOR'], ['NightElf', 'WARRIOR'], ['Skyborne', 'WARRIOR']],
};

export const ALL_STARTS = {
  Horde: [['Orc', ['WARRIOR', 'HUNTER', 'ROGUE', 'SHAMAN', 'WARLOCK']], ['Troll', ['WARRIOR', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE']],
    ['Tauren', ['WARRIOR', 'HUNTER', 'SHAMAN', 'DRUID']], ['Scourge', ['WARRIOR', 'ROGUE', 'PRIEST', 'MAGE', 'WARLOCK']], ['Skyborne', ['WARRIOR']]]
    .flatMap(([race, classes]) => classes.map((c) => [race, c])),
  Alliance: [['Human', ['WARRIOR', 'PALADIN', 'ROGUE', 'PRIEST', 'MAGE', 'WARLOCK']], ['Dwarf', ['WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST']],
    ['Gnome', ['WARRIOR', 'ROGUE', 'MAGE', 'WARLOCK']], ['NightElf', ['WARRIOR', 'HUNTER', 'ROGUE', 'PRIEST', 'DRUID']], ['Skyborne', ['WARRIOR']]]
    .flatMap(([race, classes]) => classes.map((c) => [race, c])),
};

export function storeFacts(store = join(repoRoot, 'data', 'forever', 'store')) {
  const xp = {}, counts = {};
  const file = join(store, 'quest.jsonl');
  if (!existsSync(file)) return { xp, counts };
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    if (!line) continue;
    const r = JSON.parse(line);
    const base = r.fields?.extra?.xp;
    if (typeof base === 'number' && base > 0) xp[r.id] = base;
    const wanted = (r.fields?.objectives ?? []).filter((o) => o.kind === 'requirement' && o.text);
    if (wanted.length) counts[r.id] = Object.fromEntries(wanted.map((o) => [o.text.toLowerCase(), o.count ?? 1]));
  }
  return { xp, counts };
}

const EXTRA_FILES = ['Features/Route/Fill.lua', 'Sources/Aggregate/Adapter.lua'];

export async function benchFaction(faction, { addons = addonRoot, frames = defaultFrames(), from = 1, to = 30, sources = ['route', 'aggregate'], starts = STARTS[faction], startMap, facts = storeFacts(), killSeconds, walkSpeed, groups = false } = {}) {
  const runs = [];
  for (const [race, cls] of starts) for (const source of sources) runs.push({ source, race, class: cls, from, to, ...(startMap ? { startMap } : {}), ...(groups ? { groups } : {}) });
  return auditFaction(faction, {
    addons, frames,
    then: async (lua, load) => {
      for (const f of EXTRA_FILES) await load(join(addons, 'Tauracle', f), `Tauracle/${f}`);
      if (killSeconds) await lua.doString(`__addon_ns.RouteFill.KILL_SECONDS = ${Number(killSeconds)}`);
      if (walkSpeed) await lua.doString(`__addon_ns.Facade.Route.WALK_SPEED = ${Number(walkSpeed)}`);
      await lua.doString('__routes = { route = __routes[1].guides, aggregate = __routes[2] and __routes[2].guides or {} }');
      await lua.doString(`__model = ${modelLua()}; __need = ${toLua(Object.fromEntries(XP_TO_LEVEL.map((v, i) => [i, v])))}; __runs = ${toLua(runs)}`);
      await lua.doString(`__baseXp = ${toLua(facts.xp)}; __counts = ${toLua(facts.counts)}`);
      await load(join(repoRoot, 'tools', 'route-bench.lua'), 'tools/route-bench.lua');
      const results = await globalAsJson(lua, '__bench');
      return runs.map((r, i) => ({ ...r, ...results[i] }));
    },
  });
}

export const BANDS = [[1, 9], [10, 19], [20, 29]];

const sum = (levels, lo, hi, field) => Object.entries(levels ?? {}).filter(([l]) => Number(l) >= lo && Number(l) <= hi).reduce((n, [, v]) => n + (v[field] ?? 0), 0);

export function bandRows(run, bands = BANDS) {
  const lo = Math.min(...bands.map((b) => b[0])), hi = Math.max(...bands.map((b) => b[1]));
  return (bands.length > 1 ? [...bands, [lo, hi]] : bands).map(([a, b]) => {
    const f = (k) => sum(run.levels, a, b, k);
    const seconds = f('seconds'), xp = f('quest') + f('kill') + f('grind');
    return {
      band: `${a}-${b}`, hours: seconds / 3600, xpPerHour: seconds ? xp / (seconds / 3600) : 0, turnins: f('turnins'),
      zones: f('zones'), crossings: f('crossings'), flights: f('flights'), perStop: f('stops') ? f('turnins') / f('stops') : 0,
      held: f('held'), accepts: f('accepts'), grindShare: xp ? f('grind') / xp : 0, travelShare: seconds ? f('travel') / seconds : 0,
    };
  });
}

export function questChoice(route, aggregate) {
  const rate = (q) => (q.seconds > 0 ? q.xp / (q.seconds / 3600) : Infinity);
  const ids = (run) => new Map(run.quests.map((q) => [q.questId, q]));
  const r = ids(route), a = ids(aggregate);
  const only = (x, y) => [...x.values()].filter((q) => !y.has(q.questId)).map((q) => ({ ...q, perHour: rate(q) }));
  const median = (list) => {
    const s = list.map(rate).filter(Number.isFinite).sort((p, q) => p - q);
    return s.length ? s[Math.floor(s.length / 2)] : 0;
  };
  const both = [...r.keys()].filter((q) => a.has(q)).length;
  const aggRate = median(aggregate.quests);
  return {
    both, routeOnly: only(r, a).length, aggregateOnly: only(a, r).length,
    missingHighValue: only(r, a).filter((q) => q.perHour > aggRate).sort((p, q) => q.perHour - p.perHour),
    extraLowValue: only(a, r).filter((q) => q.perHour < aggRate / 2).sort((p, q) => p.perHour - q.perHour),
    aggregateMedianPerHour: aggRate,
  };
}

const listed = (x) => (Array.isArray(x) ? x : Object.values(x ?? {}));

export const dropped = (run) => ({ orphans: listed(run.orphans), skipped: listed(run.skipped) });

const f1 = (v) => (Number.isFinite(v) ? v.toFixed(1) : '-');
const f0 = (v) => (Number.isFinite(v) ? Math.round(v).toString() : '-');

export function formatRuns(faction, runs) {
  const lines = [];
  const pairs = new Map();
  for (const run of runs) {
    const key = `${run.race} ${run.class}`;
    pairs.set(key, { ...(pairs.get(key) ?? {}), [run.source]: run });
  }
  lines.push(`${faction} | band | source | hours | xp/h | turn-ins | zones | crossings | flights | turn-ins/stop | held | grind% | travel%`);
  for (const [key, pair] of pairs) {
    for (const source of ['route', 'aggregate']) {
      const run = pair[source];
      if (!run) continue;
      const bands = run.from >= 30 ? [[run.from, run.to - 1]] : BANDS;
      for (const r of bandRows(run, bands)) {
        lines.push(`${key} | ${r.band} | ${source} | ${f1(r.hours)} | ${f0(r.xpPerHour)} | ${r.turnins} | ${r.zones} | ${r.crossings} | ${r.flights} | ${f1(r.perStop)} | ${r.held}/${r.accepts} | ${f0(100 * r.grindShare)} | ${f0(100 * r.travelShare)}`);
      }
      const d = dropped(run);
      lines.push(`${key} | ${source} accepted and never turned in ${d.orphans.length} (${d.orphans.slice(0, 10).join(' ')}); accepted after their turn-in band ${d.skipped.length} (${d.skipped.slice(0, 10).join(' ')})`);
      if (run.ended) lines.push(`${key} | ${source} ran out of steps at ${run.ended}${run.stuck ? `, stuck on ${run.stuck}` : ''}`);
      else if (run.stuck) lines.push(`${key} | ${source} stuck on ${run.stuck}`);
    }
    if (pair.route && pair.aggregate) {
      const c = questChoice(pair.route, pair.aggregate);
      const top = (list) => list.slice(0, 5).map((q) => `${q.questId}@${q.level}:${f0(q.perHour)}`).join(' ');
      lines.push(`${key} | quests: both ${c.both}, RestedXP only ${c.routeOnly}, aggregate only ${c.aggregateOnly}; missing high-value ${c.missingHighValue.length} (${top(c.missingHighValue)}); extra low-value ${c.extraLowValue.length} (${top(c.extraLowValue)})`);
    }
  }
  return lines.join('\n');
}

export function summary(runs) {
  const out = {};
  for (const source of [...new Set(runs.map((r) => r.source))]) {
    const rows = runs.filter((r) => r.source === source).map((r) => ({ ...bandRows(r, [[r.from, r.to - 1]])[0], orphans: dropped(r).orphans.length, skipped: dropped(r).skipped.length }));
    const mean = (k) => rows.reduce((n, r) => n + r[k], 0) / rows.length;
    out[source] = { runs: rows.length, hours: mean('hours'), xpPerHour: mean('xpPerHour'), zones: mean('zones'), crossings: mean('crossings'),
      perStop: mean('perStop'), travelShare: mean('travelShare'), held: mean('held'), orphans: mean('orphans'), skipped: mean('skipped') };
  }
  return out;
}

const formatSummary = (faction, s) => Object.entries(s).map(([source, m]) => `${faction} ${source}: ${m.runs} runs, mean ${f1(m.hours)} h, ${f0(m.xpPerHour)} xp/h, ${f1(m.zones)} zone changes, ${f1(m.crossings)} crossings, ${m.perStop.toFixed(2)} turn-ins/stop, ${f0(100 * m.travelShare)}% travel, ${f1(m.held)} held accepts, ${f1(m.orphans)} accepted never turned in, ${f1(m.skipped)} accepted after their turn-in band`).join('\n');

async function main() {
  const { values } = parseArgs({ options: { faction: { type: 'string' }, from: { type: 'string' }, to: { type: 'string' }, source: { type: 'string' }, json: { type: 'boolean' }, out: { type: 'string' }, addons: { type: 'string' }, map: { type: 'string' }, all: { type: 'boolean' }, 'kill-seconds': { type: 'string' }, 'walk-speed': { type: 'string' }, groups: { type: 'boolean' } } });
  const factions = values.faction ? [values.faction] : ['Horde', 'Alliance'];
  const outDir = values.out ?? join(repoRoot, '.work', 'route-bench');
  mkdirSync(outDir, { recursive: true });
  const frames = defaultFrames();
  const facts = storeFacts();
  for (const faction of factions) {
    const runs = await benchFaction(faction, {
      frames, facts, addons: values.addons ?? addonRoot, from: Number(values.from ?? 1), to: Number(values.to ?? 30),
      sources: (values.source ?? 'route,aggregate').split(','), startMap: values.map ? Number(values.map) : undefined,
      starts: (values.all ? ALL_STARTS : STARTS)[faction], killSeconds: values['kill-seconds'], walkSpeed: values['walk-speed'], groups: values.groups,
    });
    writeFileSync(join(outDir, `${faction}.json`), JSON.stringify(runs, null, 1));
    if (!values.json) console.log(formatRuns(faction, runs));
    console.log(formatSummary(faction, summary(runs)));
  }
}

if (process.argv[1]?.endsWith('route-bench.mjs')) await main();
