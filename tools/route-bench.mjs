import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from './config.mjs';
import { globalAsJson } from './lua.mjs';
import { auditFaction, defaultFrames, toLua } from './route-audit.mjs';
import { CLASS_IDS } from './forever/extract/whatstraining.mjs';
import { hasBit, raceClasses } from './races.mjs';
import { MODEL, XP_TO_LEVEL } from './route-model.mjs';
import { readQuestData } from './route.mjs';

export { MODEL, XP_TO_LEVEL } from './route-model.mjs';

const modelLua = (over) =>
  toLua({
    ...Object.fromEntries(
      ['mountLevel', 'riding', 'mountType', 'swiftnessLevels', 'deathShare'].map((k) => [
        k,
        over[k] ?? MODEL[k].value,
      ]),
    ),
    objectiveCap: MODEL.objectiveCap.value,
    learnYards: MODEL.learnYards.value,
    crossingSeconds: MODEL.crossingSeconds.value,
    talkSeconds: MODEL.talkSeconds.value,
    stopYards: MODEL.stopYards.value,
  });

export const STARTS = {
  Horde: [
    ['Orc', 'WARRIOR'],
    ['Troll', 'WARRIOR'],
    ['Tauren', 'DRUID'],
    ['Scourge', 'WARRIOR'],
    ['Skyborne', 'WARRIOR'],
  ],
  Alliance: [
    ['Human', 'WARRIOR'],
    ['Dwarf', 'WARRIOR'],
    ['Gnome', 'WARRIOR'],
    ['NightElf', 'WARRIOR'],
    ['Skyborne', 'WARRIOR'],
  ],
};

/** Every race and class pair of `faction` the Forever quest data proves playable. */
export function allStarts(faction, dir = join(repoRoot, 'data', 'quests')) {
  const starts = raceClasses(
    readQuestData(dir, faction).flatMap((m) => m.quests ?? []),
    faction,
  );
  if (!starts.length) throw new Error(`no quest data in ${dir}: run node tools/questie.mjs`);
  return starts;
}

export function storeFacts(store = join(repoRoot, 'data', 'forever', 'store')) {
  const xp = {},
    counts = {};
  const file = join(store, 'quest.jsonl');
  if (!existsSync(file)) return { xp, counts };
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    if (!line) continue;
    const r = JSON.parse(line);
    const base = r.fields?.extra?.xp;
    if (typeof base === 'number' && base > 0) xp[r.id] = base;
    const wanted = (r.fields?.objectives ?? []).filter((o) => o.kind === 'requirement' && o.text);
    if (wanted.length)
      counts[r.id] = Object.fromEntries(wanted.map((o) => [o.text.toLowerCase(), o.count ?? 1]));
  }
  return { xp, counts };
}

/** { [class token]: { [spell id]: the level the class learns it } } for `ids`, from the store. */
export function spellLevels(ids, store = join(repoRoot, 'data', 'forever', 'store')) {
  const out = {},
    wanted = new Set(ids);
  const file = join(store, 'spell.jsonl');
  if (!existsSync(file)) return out;
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    const id = Number(/^\{"id":(\d+),/.exec(line)?.[1]);
    if (!wanted.has(id)) continue;
    const { classMask, level } = JSON.parse(line).fields;
    for (const [token, classId] of Object.entries(CLASS_IDS)) {
      if (level > 0 && hasBit(classMask, 2 ** (classId - 1))) {
        out[token] ??= {};
        out[token][id] = level;
      }
    }
  }
  return out;
}

const EXTRA_FILES = [
  'Features/Route/Fill.lua',
  'Features/Route/Pace.lua',
  'Sources/Aggregate/Adapter.lua',
];

/** Each rule the walk can follow as the game and the addon do; none on is the yardstick as it was. */
export const RULES = ['holds', 'logLimit', 'chains', 'pace', 'deathSeconds', 'ahead'];
export const AS_PLAYED = { holds: true, logLimit: MODEL.logLimit.value, chains: true, pace: true };
const rulesOn = (rules = {}) =>
  Object.fromEntries(
    RULES.filter(
      (k) => rules[k] !== undefined && rules[k] !== false && (k === 'ahead' || rules[k]),
    ).map((k) => [k, rules[k]]),
  );

export async function benchFaction(
  faction,
  {
    addons = addonRoot,
    frames = defaultFrames(),
    from = 1,
    to = 30,
    sources = ['route', 'aggregate'],
    starts = STARTS[faction],
    startMap,
    facts = storeFacts(),
    killSeconds,
    walkSpeed,
    groups = false,
    rules = {},
    model = {},
  } = {},
) {
  const runs = [];
  for (const [race, cls] of starts)
    for (const source of sources)
      runs.push({
        source,
        race,
        class: cls,
        from,
        to,
        ...(startMap ? { startMap } : {}),
        ...(groups ? { groups } : {}),
      });
  return auditFaction(faction, {
    addons,
    frames,
    afterLoad: async (lua, load) => {
      for (const f of EXTRA_FILES) await load(join(addons, 'Tauracle', f), `Tauracle/${f}`);
      if (killSeconds)
        await lua.doString(`__addon_ns.RouteFill.KILL_SECONDS = ${Number(killSeconds)}`);
      if (walkSpeed)
        await lua.doString(`__addon_ns.Facade.Route.WALK_SPEED = ${Number(walkSpeed)}`);
      await lua.doString(
        '__routes = { route = __routes[1].guides, aggregate = __routes[2] and __routes[2].guides or {} }',
      );
      await lua.doString(
        `__model = ${modelLua(model)}; __need = ${toLua(Object.fromEntries(XP_TO_LEVEL.map((v, i) => [i, v])))}; __runs = ${toLua(runs)}`,
      );
      await lua.doString(`__baseXp = ${toLua(facts.xp)}; __counts = ${toLua(facts.counts)}`);
      await lua.doString(`local P, T = __addon_ns.RoutePace, __addon_ns.Threat
__spells = { P.CAT }
for id in pairs(P.FORMS) do __spells[#__spells + 1] = id end
for _, list in pairs(T.TANKS) do for _, id in ipairs(list) do __spells[#__spells + 1] = id end end`);
      await lua.doString(
        `__known = ${toLua(spellLevels(await globalAsJson(lua, '__spells')))}; __options = ${toLua(rulesOn(rules))}`,
      );
      await load(join(repoRoot, 'tools', 'route-bench.lua'), 'tools/route-bench.lua');
      const results = await globalAsJson(lua, '__bench');
      runs.forEach((r, i) => {
        if (!results[i].startMap)
          throw new Error(
            `no start point for ${faction} ${r.race} ${r.class}: no guide of the route starts it`,
          );
      });
      return runs.map((r, i) => ({ ...r, ...results[i] }));
    },
  });
}

export const BANDS = [
  [1, 9],
  [10, 19],
  [20, 29],
];

const sum = (levels, lo, hi, field) =>
  Object.entries(levels ?? {})
    .filter(([l]) => Number(l) >= lo && Number(l) <= hi)
    .reduce((n, [, v]) => n + (v[field] ?? 0), 0);

export function bandRows(run, bands = BANDS) {
  const lo = Math.min(...bands.map((b) => b[0])),
    hi = Math.max(...bands.map((b) => b[1]));
  return (bands.length > 1 ? [...bands, [lo, hi]] : bands).map(([a, b]) => {
    const f = (k) => sum(run.levels, a, b, k);
    const seconds = f('seconds'),
      xp = f('quest') + f('kill') + f('grind');
    return {
      band: `${a}-${b}`,
      hours: seconds / 3600,
      xpPerHour: seconds ? xp / (seconds / 3600) : 0,
      turnins: f('turnins'),
      zones: f('zones'),
      crossings: f('crossings'),
      flights: f('flights'),
      perStop: f('stops') ? f('turnins') / f('stops') : 0,
      held: f('held'),
      accepts: f('accepts'),
      grindShare: xp ? f('grind') / xp : 0,
      travelShare: seconds ? f('travel') / seconds : 0,
      overHold: f('overHold'),
      overSolo: f('overSolo'),
      deaths: f('deaths'),
      deathHours: f('death') / 3600,
    };
  });
}

export function questChoice(route, aggregate) {
  const rate = (q) => (q.seconds > 0 ? q.xp / (q.seconds / 3600) : Infinity);
  const ids = (run) => new Map(run.quests.map((q) => [q.questId, q]));
  const r = ids(route),
    a = ids(aggregate);
  const only = (x, y) =>
    [...x.values()].filter((q) => !y.has(q.questId)).map((q) => ({ ...q, perHour: rate(q) }));
  const median = (list) => {
    const s = list
      .map(rate)
      .filter(Number.isFinite)
      .sort((p, q) => p - q);
    return s.length ? s[Math.floor(s.length / 2)] : 0;
  };
  const both = [...r.keys()].filter((q) => a.has(q)).length;
  const aggRate = median(aggregate.quests);
  return {
    both,
    routeOnly: only(r, a).length,
    aggregateOnly: only(a, r).length,
    missingHighValue: only(r, a)
      .filter((q) => q.perHour > aggRate)
      .sort((p, q) => q.perHour - p.perHour),
    extraLowValue: only(a, r)
      .filter((q) => q.perHour < aggRate / 2)
      .sort((p, q) => p.perHour - q.perHour),
    aggregateMedianPerHour: aggRate,
  };
}

const listed = (x) => (Array.isArray(x) ? x : Object.values(x ?? {}));

export const dropped = (run) => ({ orphans: listed(run.orphans), skipped: listed(run.skipped) });

const f1 = (v) => (Number.isFinite(v) ? v.toFixed(1) : '-');
const f0 = (v) => (Number.isFinite(v) ? Math.round(v).toString() : '-');

const riskText = (m) =>
  `${f1(m.overHold)} pulls over the hold limit, ${f1(m.overSolo)} over the solo limit, ${f1(m.deaths)} deaths expected (${f1(m.deathHours)} h counted), fullest log ${m.fullest}`;

export function formatRuns(faction, runs, rules) {
  const lines = [];
  const pairs = new Map();
  for (const run of runs) {
    const key = `${run.race} ${run.class}`;
    pairs.set(key, { ...(pairs.get(key) ?? {}), [run.source]: run });
  }
  lines.push(
    `${faction} | band | source | hours | xp/h | turn-ins | zones | crossings | flights | turn-ins/stop | held | grind% | travel%`,
  );
  for (const [key, pair] of pairs) {
    for (const source of ['route', 'aggregate']) {
      const run = pair[source];
      if (!run) continue;
      const bands = run.from >= 30 ? [[run.from, run.to - 1]] : BANDS;
      for (const r of bandRows(run, bands)) {
        lines.push(
          `${key} | ${r.band} | ${source} | ${f1(r.hours)} | ${f0(r.xpPerHour)} | ${r.turnins} | ${r.zones} | ${r.crossings} | ${r.flights} | ${f1(r.perStop)} | ${r.held}/${r.accepts} | ${f0(100 * r.grindShare)} | ${f0(100 * r.travelShare)}`,
        );
      }
      const d = dropped(run);
      lines.push(
        `${key} | ${source} accepted and never turned in ${d.orphans.length} (${d.orphans.slice(0, 10).join(' ')}); accepted after their turn-in band ${d.skipped.length} (${d.skipped.slice(0, 10).join(' ')})`,
      );
      if (rules)
        lines.push(
          `${key} | ${source} ${riskText({ ...bandRows(run, [[run.from, run.to - 1]])[0], fullest: run.fullest })}`,
        );
      if (run.ended)
        lines.push(
          `${key} | ${source} ran out of steps at ${run.ended}${run.stuck ? `, stuck on ${run.stuck}` : ''}`,
        );
      else if (run.stuck) lines.push(`${key} | ${source} stuck on ${run.stuck}`);
    }
    if (pair.route && pair.aggregate) {
      const c = questChoice(pair.route, pair.aggregate);
      const top = (list) =>
        list
          .slice(0, 5)
          .map((q) => `${q.questId}@${q.level}:${f0(q.perHour)}`)
          .join(' ');
      lines.push(
        `${key} | quests: both ${c.both}, RestedXP only ${c.routeOnly}, aggregate only ${c.aggregateOnly}; missing high-value ${c.missingHighValue.length} (${top(c.missingHighValue)}); extra low-value ${c.extraLowValue.length} (${top(c.extraLowValue)})`,
      );
    }
  }
  return lines.join('\n');
}

export function summary(runs) {
  const out = {};
  for (const source of [...new Set(runs.map((r) => r.source))]) {
    const rows = runs
      .filter((r) => r.source === source)
      .map((r) => ({
        ...bandRows(r, [[r.from, r.to - 1]])[0],
        orphans: dropped(r).orphans.length,
        skipped: dropped(r).skipped.length,
        fullest: r.fullest ?? 0,
      }));
    const mean = (k) => rows.reduce((n, r) => n + r[k], 0) / rows.length;
    out[source] = {
      runs: rows.length,
      hours: mean('hours'),
      xpPerHour: mean('xpPerHour'),
      zones: mean('zones'),
      crossings: mean('crossings'),
      perStop: mean('perStop'),
      travelShare: mean('travelShare'),
      held: mean('held'),
      orphans: mean('orphans'),
      skipped: mean('skipped'),
      overHold: mean('overHold'),
      overSolo: mean('overSolo'),
      deaths: mean('deaths'),
      deathHours: mean('deathHours'),
      fullest: Math.max(...rows.map((r) => r.fullest)),
    };
  }
  return out;
}

/** The parameters the rules in use rest on, each with its label, basis and in-game check. */
export function formatRules(rules, model = {}) {
  const flag = (k) => k.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);
  const on = new Set(Object.keys(rulesOn(rules)).map(flag));
  return Object.entries(MODEL)
    .filter(([_name, p]) => on.has(p.option) || p.option === 'death-share')
    .map(
      ([name, p]) =>
        `${name}${p.value === null ? '' : ` ${rules[name] ?? model[name] ?? p.value}`} [${p.label}]: ${p.basis}. Check: ${p.check}`,
    )
    .join('\n');
}

const formatSummary = (faction, s, rules) =>
  Object.entries(s)
    .map(
      ([source, m]) =>
        `${faction} ${source}: ${m.runs} runs, mean ${f1(m.hours)} h, ${f0(m.xpPerHour)} xp/h, ${f1(m.zones)} zone changes, ${f1(m.crossings)} crossings, ${m.perStop.toFixed(2)} turn-ins/stop, ${f0(100 * m.travelShare)}% travel, ${f1(m.held)} held accepts, ${f1(m.orphans)} accepted never turned in, ${f1(m.skipped)} accepted after their turn-in band${rules ? `, ${riskText(m)}` : ''}`,
    )
    .join('\n');

async function main() {
  const { values } = parseArgs({
    options: {
      faction: { type: 'string' },
      from: { type: 'string' },
      to: { type: 'string' },
      source: { type: 'string' },
      json: { type: 'boolean' },
      out: { type: 'string' },
      addons: { type: 'string' },
      map: { type: 'string' },
      all: { type: 'boolean' },
      'kill-seconds': { type: 'string' },
      'walk-speed': { type: 'string' },
      groups: { type: 'boolean' },
      'as-played': { type: 'boolean' },
      holds: { type: 'boolean' },
      'log-limit': { type: 'string' },
      chains: { type: 'boolean' },
      pace: { type: 'boolean' },
      'mount-level': { type: 'string' },
      'death-seconds': { type: 'string' },
      'death-share': { type: 'string' },
      ahead: { type: 'string' },
    },
  });
  const number = (v) => (v === undefined ? undefined : Number(v));
  const given = {
    ...(values['as-played'] ? AS_PLAYED : {}),
    ...rulesOn({
      holds: values.holds,
      logLimit: number(values['log-limit']),
      chains: values.chains,
      pace: values.pace,
      deathSeconds: number(values['death-seconds']),
      ahead: number(values.ahead),
    }),
  };
  const rules = Object.keys(given).length ? given : undefined;
  const model = {
    mountLevel: number(values['mount-level']),
    deathShare: number(values['death-share']),
  };
  const factions = values.faction ? [values.faction] : ['Horde', 'Alliance'];
  const outDir = values.out ?? join(repoRoot, '.work', 'route-bench');
  mkdirSync(outDir, { recursive: true });
  if (rules && !values.json) console.log(formatRules(rules, model));
  const frames = defaultFrames();
  const facts = storeFacts();
  for (const faction of factions) {
    const runs = await benchFaction(faction, {
      frames,
      facts,
      addons: values.addons ?? addonRoot,
      from: Number(values.from ?? 1),
      to: Number(values.to ?? 30),
      sources: (values.source ?? 'route,aggregate').split(','),
      startMap: values.map ? Number(values.map) : undefined,
      starts: values.all ? allStarts(faction) : STARTS[faction],
      killSeconds: values['kill-seconds'],
      walkSpeed: values['walk-speed'],
      groups: values.groups,
      rules,
      model,
    });
    writeFileSync(join(outDir, `${faction}.json`), JSON.stringify(runs, null, 1));
    if (!values.json) console.log(formatRuns(faction, runs, rules));
    console.log(formatSummary(faction, summary(runs), rules));
  }
}

if (process.argv[1]?.endsWith('route-bench.mjs')) await main();
