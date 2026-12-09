import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from './config.mjs';
import { globalAsJson } from './lua.mjs';
import { auditFaction, defaultFrames, toLua } from './route-audit.mjs';

export const XP_TO_LEVEL = [0, 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000, 17700,
  19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800, 67100, 71600,
  76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500, 153900, 160400, 167100,
  173900, 180800, 187900, 195000, 202300, 209800];

export const MODEL = {
  levelXp: { value: 'XP_TO_LEVEL', basis: 'levels 24-28 match Turok\'s leveling tracker (quest + kill + other per finished level, and its 41400 at 28); the rest UNVERIFIED on Forever', check: 'note UnitXPMax("player") (the bar\'s total) at each new level; the leveling tracker keeps it per level in TauracleCharacter.leveling' },
  questXp: { value: null, from: 'Features/Quests/Rules.lua Rules.Xp over the store\'s base xp (Wowhead list, data/forever/store/quest.jsonl extra.xp), else QuestieDB QuestXP', basis: 'Rules.XP_FLOOR is measured (13 turn-ins); the base amounts are Forever data; 7 of Turok\'s turn-ins at 28 match their prediction exactly (tools/calibrate.mjs, 2026-12-09)', check: 'none needed beyond Rules.XP_FLOOR\'s own spec' },
  mobXp: { value: null, from: 'Fill.MobXp', basis: 'UNVERIFIED on Forever: the Classic mob experience formula (Fill.BASIS.mobXp); Turok\'s journal held no kill lines before 2026-12-09', check: 'kill a few mobs at a known player level, /reload, then node tools/calibrate.mjs --character <name> (kill-xp entries: experience over Fill.MobXp)' },
  killSeconds: { value: null, from: 'Fill.KILL_SECONDS, Fill.KillSeconds', basis: 'UNVERIFIED judgment: 35 seconds to kill and recover per even mob, less for lower mobs (Fill.BASIS.kill, killLevel)', check: 'grind a few minutes, /reload, then node tools/calibrate.mjs --character <name> (chained kill seconds); route-bench --kill-seconds shows whether the 1-30 comparison depends on it' },
  itemKills: { value: null, from: 'Fill.ITEM_KILLS and the QuestSource drop rate', basis: 'drop rates from the data; UNVERIFIED judgment: 2 kills an item where it has none', check: 'count kills per quest item on a collect quest' },
  objectSeconds: { value: null, from: 'Fill.OBJECT_SECONDS', basis: 'UNVERIFIED judgment: 20 seconds to reach and loot a quest object', check: 'time a few object loots' },
  count: { value: null, from: 'the store requirement amount (Wowhead tooltips name one only above 1, so a named requirement with none is 1), else Fill.COUNT', basis: 'UNVERIFIED judgment: an objective the store names no requirement for asks for 8 (Fill.BASIS.count)', check: 'read the count in the quest log' },
  walkSpeed: { value: null, from: 'Route.WALK_SPEED (7 yards a second), straight lines', basis: 'UNVERIFIED: run speed 7 yd/s; straight lines ignore terrain, so walking is a lower bound; Turok\'s journal (28 moves between route steps, tools/calibrate.mjs, 2026-12-09) has short hops of 6.2-7.3 yd/s, consistent with 7, and longer ones up to 15 that unlogged flights or a mount explain', check: 'time a run between two map points of known distance (/taur dump position at each end); route-bench --walk-speed shows whether the comparison depends on it' },
  flight: { value: null, from: 'Flights.Seconds (RestedXP flight times, else Flights.FLY_SPEED 19.5 yd/s), taken past Route.FLY_FROM (800 yards) when the two flight masters are known', basis: 'flight times are RestedXP data; FLY_SPEED is their median; 3 of Turok\'s flights took within 1 s of the data\'s time (tools/calibrate.mjs, 2026-12-09)', check: 'time a flight the data has no time for' },
  learnYards: { value: 400, basis: 'judgment: a flight path counts as learned once the walk passes within Port.TURNIN_DETOUR (400 yards) of its master, the detour Tauracle\'s flight path stops take', check: 'none: a model choice, the same for both routes' },
  crossingSeconds: { value: 300, basis: 'UNVERIFIED judgment: five minutes for a boat or zeppelin crossing (walk to the dock, wait, ride)', check: 'time three crossings door to door' },
  talkSeconds: { value: 10, basis: 'UNVERIFIED judgment: ten seconds to accept or hand in one quest at a giver already reached', check: 'time a few accepts and turn-ins' },
  objectiveCap: { value: 3600, basis: 'judgment: no objective takes over an hour; a slower estimate is data the model cannot read (a pickpocketed item, a unique item\'s chance drop), the same for both routes', check: 'time the slowest objectives the bench reports (its trace) in the game' },
  stopYards: { value: 40, basis: 'tools/route-audit.mjs NPC_YARDS: turn-ins within 40 yards of the last are one stop', check: 'none: a model choice' },
  grind: { value: null, from: 'Fill.MobXp and Fill.KillSeconds of an even normal mob', basis: 'UNVERIFIED, as mobXp and killSeconds', check: 'as mobXp and killSeconds' },
};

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

export async function benchFaction(faction, { addons = addonRoot, frames = defaultFrames(), from = 1, to = 30, sources = ['route', 'aggregate'], starts = STARTS[faction], startMap, facts = storeFacts(), killSeconds, walkSpeed } = {}) {
  const runs = [];
  for (const [race, cls] of starts) for (const source of sources) runs.push({ source, race, class: cls, from, to, ...(startMap ? { startMap } : {}) });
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
  const { values } = parseArgs({ options: { faction: { type: 'string' }, from: { type: 'string' }, to: { type: 'string' }, source: { type: 'string' }, json: { type: 'boolean' }, out: { type: 'string' }, addons: { type: 'string' }, map: { type: 'string' }, all: { type: 'boolean' }, 'kill-seconds': { type: 'string' }, 'walk-speed': { type: 'string' } } });
  const factions = values.faction ? [values.faction] : ['Horde', 'Alliance'];
  const outDir = values.out ?? join(repoRoot, '.work', 'route-bench');
  mkdirSync(outDir, { recursive: true });
  const frames = defaultFrames();
  const facts = storeFacts();
  for (const faction of factions) {
    const runs = await benchFaction(faction, {
      frames, facts, addons: values.addons ?? addonRoot, from: Number(values.from ?? 1), to: Number(values.to ?? 30),
      sources: (values.source ?? 'route,aggregate').split(','), startMap: values.map ? Number(values.map) : undefined,
      starts: (values.all ? ALL_STARTS : STARTS)[faction], killSeconds: values['kill-seconds'], walkSpeed: values['walk-speed'],
    });
    writeFileSync(join(outDir, `${faction}.json`), JSON.stringify(runs, null, 1));
    if (!values.json) console.log(formatRuns(faction, runs));
    console.log(formatSummary(faction, summary(runs)));
  }
}

if (process.argv[1]?.endsWith('route-bench.mjs')) await main();
