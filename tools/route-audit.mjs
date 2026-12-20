/**
 * Route accuracy audit: every step of each faction's compiled routes (addon/Tauracle_Route<Faction>/Route.lua, the
 * RestedXP guides of both variants, and Aggregate.lua) that some character can have as its current step, run through
 * the addon's own Route:Aim and Route:Guide (Features/Route/Service.lua) over the quest data the game reads
 * (Tauracle_Data with Generated/Plan.lua), on the client's map frames (db2 UiMap and UiMapAssignment, as
 * HereBeDragons reads them). It flags an arrow that rests off the guide's point (a giver from the previous step, an
 * objective from the step's own point, each objective alone), a crossing or dock planned to a target in reach, a step
 * with no arrow, a collect whose objective index is not its item's, a shipped Next Step spot off its objective, an
 * accept of a quest the threat check holds even at the guide's top level, data the quest lacks, and an Aggregate.lua the compiler would no longer write. A disagreement with the guide is settled
 * by QuestieDB as a third source; one where QuestieDB sides with the data is the guide's and not counted.
 * Usage: node tools/route-audit.mjs [--faction Horde|Alliance] [--addons <addon dir>] [--out <dir>] [--json] [--known | --known-holds]
 * Exits 1 when any step misdirects. --known rewrites tests/fixtures/route-audit/<faction>.known.json, the misdirections
 * tests/route-audit.test.mjs lets stand, from this run; --known-holds rewrites only their held accepts, prints each one it
 * adds or drops (held-added / held-removed), and exits 0.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, loadConfig, repoRoot } from './config.mjs';
import { liveOptions } from './web.mjs';
import { createEngine, globalAsJson, readGlobals } from './lua.mjs';
import { loadUiMapFrames } from './forever/maps.mjs';
import {
  aggregateModel,
  areaIds,
  buildAggregate,
  compileInstalled,
  questOrderFaults,
  foreverWithReputation,
  readForeverFacts,
  guidesFor,
  readArrowQuestData,
  readQuestData,
  readQuestXp,
  renderAggregateLua,
  renderRouteLua,
  zoneIds,
} from './route.mjs';
import { RACES, factionRaces } from './races.mjs';

export const NPC_YARDS = 40;
export const OBJECTIVE_YARDS = 250;
export const CROSSING_YARDS = 150;

const ADDON_FILES = [
  'Core/Boot.lua',
  'Core/Facade.lua',
  'Core/ClientApi/Base.lua',
  'Core/ClientApi/Map.lua',
  'Core/ClientApi/Quests.lua',
  'Core/ClientApi/Frames.lua',
  'Core/ClientApi/Travel.lua',
  'Core/Events.lua',
  'Core/CombatQueue.lua',
  'Kernel/Provenance.lua',
  'Kernel/Journal.lua',
  'Kernel/Plan.lua',
  'Kernel/Settings.lua',
  'Kernel/Features.lua',
  'Kernel/Notices.lua',
  'Kernel/SourceRegistry.lua',
  'Adapters/Settings/Memory.lua',
  'Display/MapPins.lua',
  'Display/RouteLine.lua',
  'Display/Arrow.lua',
  'Generated/Plan.lua',
  'Sources/Quests/Port.lua',
  'Sources/RestedXP/Travel.lua',
  'Sources/NextStep/Data.lua',
  'Sources/NextStep/Adapter.lua',
  'Sources/TauracleData/Adapter.lua',
  'Sources/TauracleData/World.lua',
  'Sources/TauracleData/Quests.lua',
  'Features/Quests/Options.lua',
  'Features/Quests/Rules.lua',
  'Features/Quests/Objectives.lua',
  'Features/Quests/Spots.lua',
  'Features/Route/Options.lua',
  'Features/Route/Filter.lua',
  'Features/Route/Port.lua',
  'Features/Route/Guide.lua',
  'Features/Route/Service.lua',
  'Features/Travel/Flights.lua',
  'Features/Automation/Options.lua',
  'Features/Survival/Options.lua',
  'Features/Survival/Threat.lua',
  'Features/Survival/Holds.lua',
];
const DATA_FILES = ['Begin.lua', 'Zones.lua', 'Mobs.lua', 'Travel.lua', 'Quests.lua', 'End.lua'];

export const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^-?\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

export const defaultFrames = () =>
  loadUiMapFrames({
    db2Dir: join(repoRoot, 'data', 'forever', 'out', 'db2'),
    rawCacheRoot: liveOptions().rawCacheRoot,
  });

const framesLua = (frames) =>
  toLua(
    Object.fromEntries(
      frames
        .ids()
        .map((id) => {
          const m = frames.map(id);
          return [id, { id, name: m.name, parent: m.parent, type: m.type, ...(m.frame ?? {}) }];
        })
        .filter(([, m]) => m.inst !== undefined),
    ),
  );

/** QuestieDB's dump (tools/questie.mjs): { npcs: id -> points, quests: id -> quest }, map units 0..1. */
export function questieIndex(dir) {
  const npcs = new Map(),
    quests = new Map();
  if (!existsSync(dir)) return { npcs, quests };
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    const data = JSON.parse(readFileSync(join(dir, f), 'utf8'));
    for (const n of data.npcs ?? []) {
      const had = npcs.get(n.id) ?? npcs.set(n.id, []).get(n.id);
      had.push(...(n.points ?? []));
      for (const line of n.paths ?? [])
        had.push(...(line.points ?? []).map(([x, y]) => ({ uiMapId: line.uiMapId, x, y })));
    }
    for (const q of data.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
  }
  return { npcs, quests };
}

const yards = (a, b) => (a && b && a.inst === b.inst ? Math.hypot(a.x - b.x, a.y - b.y) : null);

/**
 * A disagreement settled by QuestieDB as the third source beside the guide and Tauracle_Data: "data" when QuestieDB
 * has the place near the guide's point and not near the arrow's (the arrow is wrong), "guide" when the reverse (the
 * guide's own point is off), else "split" (an in-game check settles it).
 */
export function majority(finding, questie, frames, limit) {
  const pts = [];
  if (finding.kind.startsWith('giver-off')) {
    for (const id of finding.npcIds ?? []) pts.push(...(questie.npcs.get(id) ?? []));
  } else if (finding.kind.startsWith('objective-off')) {
    const q = questie.quests.get(finding.questId);
    const index = finding.onlyObjective ?? finding.objective;
    const same = finding.objectiveKind
      ? (q?.objectives ?? []).findIndex(
          (o) =>
            o.kind === finding.objectiveKind && (o.id ?? null) === (finding.objectiveId ?? null),
        )
      : -1;
    const at = same >= 0 ? same + 1 : index;
    (q?.objectives ?? []).forEach((o, i) => {
      if (!at || at === i + 1) pts.push(...(o.points ?? []));
    });
    for (const o of q?.extraObjectives ?? [])
      if (!index || o.index === index) pts.push(...(o.points ?? []));
  }
  const worlds = pts.map((p) => frames.toWorld(p.uiMapId, p.x, p.y)).filter(Boolean);
  const near = (w) => worlds.some((p) => (yards(p, w) ?? Infinity) <= limit);
  const withGuide = near(finding.nearWorld),
    withData = near(finding.dataWorld);
  if (withGuide && !withData) return 'data';
  if (withData && !withGuide) return 'guide';
  return 'split';
}

const LIMIT = { 'giver-off': NPC_YARDS, 'objective-off': OBJECTIVE_YARDS };

/** Each finding with `wrong` (majority) where QuestieDB can settle it: route giver and objective spots. */
export function questiePlaces(finding, questie) {
  const q = questie.quests.get(finding.questId);
  if (!q) return [];
  if (finding.element === 'accept' || finding.element === 'turnin') {
    const accept = finding.element === 'accept';
    return [
      ...((accept ? q.starts : q.ends) ?? []),
      ...((accept ? q.starters : q.finishers) ?? []).flatMap((id) => questie.npcs.get(id) ?? []),
    ];
  }
  const index = finding.onlyObjective ?? finding.objective;
  return [
    ...(q.objectives ?? []).flatMap((o, i) => (!index || index === i + 1 ? (o.points ?? []) : [])),
    ...(q.extraObjectives ?? []).flatMap((o) =>
      !index || o.index === index ? (o.points ?? []) : [],
    ),
  ];
}

export function settle(findings, questie, frames) {
  return findings.map((r) => {
    if (r.kind === 'no-arrow' && r.unplaced)
      return questiePlaces(r, questie).length ? r : { ...r, wrong: 'nowhere' };
    return r.source === 'route' && LIMIT[r.kind]
      ? { ...r, wrong: majority(r, questie, frames, LIMIT[r.kind]) }
      : r;
  });
}

/**
 * buildAggregate's inputs for `faction` from the files under `addons` and the store, without the value model; `reputation`
 * false reads the store alone, not QuestieDB's reputation requirements.
 */
export async function aggregateInputs(
  faction,
  {
    addons = addonRoot,
    store = join(repoRoot, 'data', 'forever', 'store'),
    reputation = true,
  } = {},
) {
  const questie = join(addons, 'Tauracle_QuestieDB', 'support', 'Forever');
  return {
    maps: { [faction]: await readArrowQuestData(join(addons, 'Tauracle_Data'), faction) },
    leveling: JSON.parse(
      readFileSync(join(repoRoot, 'data', 'research', 'leveling-zones.json'), 'utf8'),
    ),
    zones: zoneIds(readFileSync(join(questie, 'Zones', 'areaIdToUiMapId.lua'), 'utf8')),
    areas: areaIds(readFileSync(join(questie, 'Zones', 'areaIdToUiMapId.lua'), 'utf8')),
    xp: await readQuestXp(join(questie, 'QuestXP')),
    forever: reputation ? await foreverWithReputation(store) : await readForeverFacts(store),
  };
}

/** The Aggregate.lua tools/route.mjs --aggregate would write for `faction` now, from the same inputs. */
export async function rebuiltAggregate(
  faction,
  { addons = addonRoot, store = join(repoRoot, 'data', 'forever', 'store') } = {},
) {
  const built = buildAggregate({
    ...(await aggregateInputs(faction, { addons, store })),
    model: await aggregateModel(join(addons, 'Tauracle')),
    frames: defaultFrames(),
  });
  return renderAggregateLua({
    factions: { [faction]: built.factions[faction] },
    asOf: built.asOf,
    sources: built.sources,
  });
}

/** A finding per compiled route file under `addons` that differs from what its compiler writes now; Route.lua only with the install configured. */
export async function staleness(
  faction,
  {
    addons = addonRoot,
    wowAddons = installedAddons(),
    shipped = (f) => readFileSync(f, 'utf8'),
  } = {},
) {
  const out = [];
  const file = (name) => join(addons, `Tauracle_Route${faction}`, name);
  if ((await rebuiltAggregate(faction, { addons })) !== shipped(file('Aggregate.lua')))
    out.push({ kind: 'stale', source: 'aggregate', file: file('Aggregate.lua') });
  if (wowAddons) {
    const compiled = compileInstalled(wowAddons, readQuestData(join(repoRoot, 'data', 'quests')));
    if (
      renderRouteLua({ guides: guidesFor(compiled.guides, faction), report: compiled.report }) !==
      shipped(file('Route.lua'))
    )
      out.push({ kind: 'stale', source: 'route', file: file('Route.lua') });
  }
  return out;
}

function installedAddons() {
  try {
    return join(loadConfig().wowRoot, 'Interface', 'AddOns');
  } catch {
    return null;
  }
}

async function load(lua, file, chunk, args) {
  lua.global.set('__src', readFileSync(file, 'utf8'));
  await lua.doString(`assert(load(__src, ${JSON.stringify(`@${chunk}`)}))(${args}); __src = nil`);
}

/** { findings, stats } for one faction's routes (`aggregate` false leaves Aggregate.lua out), from the files under `addons`. */
export async function auditFaction(
  faction,
  {
    addons = addonRoot,
    frames = defaultFrames(),
    aggregate = true,
    threat = true,
    routes,
    fixture,
    afterLoad,
  } = {},
) {
  if (!frames)
    throw new Error(
      'missing the client map frames: data/forever/out/db2/manifest.json and its UiMap and UiMapAssignment CSVs in the raw web cache (node tools/forever/db2.mjs)',
    );
  const dataAddon = join(addons, 'Tauracle_Data');
  const routeDir = join(addons, `Tauracle_Route${faction}`);
  const need = [
    join(routeDir, 'Route.lua'),
    ...(aggregate ? [join(routeDir, 'Aggregate.lua')] : []),
    join(dataAddon, 'Quests.lua'),
    join(addons, 'Tauracle', 'Generated', 'Plan.lua'),
  ];
  if (!routes)
    for (const f of need)
      if (!existsSync(f))
        throw new Error(
          `missing ${f} (node tools/route.mjs [--aggregate], tools/data.mjs, tools/plan.mjs)`,
        );
  const lua = await createEngine();
  try {
    await lua.doString('__addon_ns = {}');
    for (const f of DATA_FILES)
      await load(lua, join(dataAddon, f), `Tauracle_Data/${f}`, '"Tauracle_Data", {}');
    for (const f of ADDON_FILES)
      await load(lua, join(addons, 'Tauracle', f), `Tauracle/${f}`, '"Tauracle", __addon_ns');
    await lua.doString('__routes = {}; __scratch = {}; __arrows = {}');
    if (routes) {
      for (const f of ['Route.lua', 'Aggregate.lua'])
        if (existsSync(join(routeDir, f)))
          await load(lua, join(routeDir, f), `Tauracle_Route${faction}/${f}`, '"x", __scratch');
      await lua.doString(
        `__arrows = { route = __scratch.GeneratedRoute and __scratch.GeneratedRoute.guides, aggregate = __scratch.GeneratedAggregate and __scratch.GeneratedAggregate.factions[${JSON.stringify(faction)}] }`,
      );
    }
    if (routes) {
      await lua.doString(`__routes = ${routes}`);
    } else {
      await load(
        lua,
        join(routeDir, 'Route.lua'),
        `Tauracle_Route${faction}/Route.lua`,
        '"x", __scratch',
      );
      await lua.doString(
        '__routes[#__routes + 1] = { source = "route", guides = __scratch.GeneratedRoute.guides }',
      );
      if (aggregate) {
        await load(
          lua,
          join(routeDir, 'Aggregate.lua'),
          `Tauracle_Route${faction}/Aggregate.lua`,
          '"x", __scratch',
        );
        await lua.doString(
          `__routes[#__routes + 1] = { source = "aggregate", guides = __scratch.GeneratedAggregate.factions[${JSON.stringify(faction)}] }`,
        );
      }
    }
    if (!routes)
      await lua.doString('for _, r in ipairs(__routes) do __arrows[r.source] = r.guides end');
    await lua.doString(
      `__frames = ${framesLua(frames)}; __faction = ${JSON.stringify(faction)}; __races = ${toLua(RACES.filter(([, , f]) => f === faction).map(([, , , token]) => token))}`,
    );
    await lua.doString(
      `__limits = { npc = ${NPC_YARDS}, objective = ${OBJECTIVE_YARDS}, crossing = ${CROSSING_YARDS} }`,
    );
    await lua.doString(
      `__fixture = ${
        fixture
          ? `function(ns) ${fixture}
end`
          : 'nil'
      }`,
    );
    lua.global.set('__factionRaces', factionRaces(faction));
    lua.global.set('__knownRaces', factionRaces('Alliance') + factionRaces('Horde'));
    lua.global.set('__threat', threat);
    lua.global.set('__envOnly', Boolean(afterLoad));
    await load(lua, join(repoRoot, 'tools', 'route-audit.lua'), 'tools/route-audit.lua', '');
    if (afterLoad)
      return await afterLoad(lua, (file, chunk) =>
        load(lua, file, chunk, '"Tauracle", __addon_ns'),
      );
    const result = await globalAsJson(lua, '__audit');
    if (!Array.isArray(result.findings)) result.findings = [];
    return result;
  } finally {
    lua.global.close();
  }
}

/**
 * The accepts of `guides` whose quest the vetted store (readForeverFacts) puts outside the faction's leveling route:
 * "quest-event" (a world event), "quest-unwitnessed" (only QuestieDB or the client's db2 know it) and
 * "quest-faction-store" (the store's winning faction is the other one).
 */
export function questChoice(guides, faction, facts) {
  const letter = faction === 'Horde' ? 'H' : 'A';
  const out = [];
  guides.forEach((guide, gi) => {
    guide.steps.forEach((step, si) => {
      for (const e of step.elements) {
        if (e.kind !== 'accept' || !e.questId) continue;
        const f = facts.quests.get(e.questId) ?? {};
        const kind = f.seasonal
          ? 'quest-event'
          : f.absent
            ? 'quest-unwitnessed'
            : ['A', 'H'].includes(f.faction) && f.faction !== letter
              ? 'quest-faction-store'
              : null;
        if (kind)
          out.push({
            kind,
            guide: guide.name ?? guide.variant,
            gi: gi + 1,
            step: si + 1,
            element: 'accept',
            questId: e.questId,
            storeFaction: f.faction,
          });
      }
    });
  });
  return out;
}

export const questOrder = (guides) =>
  questOrderFaults(guides).map((f) => ({
    kind: 'quest-order',
    guide: f.guide,
    step: f.step,
    element: f.element,
    questId: f.questId,
    after: f.after,
  }));

/** The faction's aggregate guides from Tauracle_Route<Faction>/Aggregate.lua under `addons`. */
export async function aggregateGuides(faction, addons = addonRoot) {
  const src = readFileSync(join(addons, `Tauracle_Route${faction}`, 'Aggregate.lua'), 'utf8');
  const { ns } = await readGlobals(
    `ns = {}
assert(load([==[${src}]==]))("Tauracle_Route${faction}", ns)`,
    ['ns'],
  );
  return ns.GeneratedAggregate.factions[faction] ?? [];
}

export const findingKey = (r) =>
  [
    r.source,
    r.kind,
    r.wrong ?? '',
    r.guide ?? '',
    r.questId ?? '',
    r.element ?? '',
    r.onlyObjective ?? r.objective ?? '',
  ].join('|');

/** The findings that misdirect: all but those QuestieDB settles against the guide. */
export const misdirecting = (settled) =>
  settled.filter((r) => r.wrong !== 'guide' && r.wrong !== 'nowhere');

export const isHeldAccept = (key) => key.split('|')[1] === 'accept-held';

/** The known list with its held accepts set to those `found` holds; every other kind stays as listed. */
export function mergeHolds(known, found) {
  const keep = known.filter((k) => !isHeldAccept(k) || found.has(k));
  const added = [...found].filter((k) => isHeldAccept(k) && !known.includes(k)).sort();
  const removed = known.filter((k) => isHeldAccept(k) && !found.has(k)).sort();
  return { known: [...new Set([...keep, ...added])].sort(), added, removed };
}

async function main() {
  const { values } = parseArgs({
    options: {
      faction: { type: 'string' },
      addons: { type: 'string' },
      out: { type: 'string' },
      json: { type: 'boolean' },
      known: { type: 'boolean' },
      'known-holds': { type: 'boolean' },
    },
  });
  const factions = values.faction ? [values.faction] : ['Alliance', 'Horde'];
  const addons = values.addons ?? addonRoot;
  const outDir = values.out ?? join(repoRoot, '.work', 'route-audit');
  mkdirSync(outDir, { recursive: true });
  const frames = defaultFrames();
  let total = 0;
  const writes = [];
  const changes = [];
  for (const faction of factions) {
    const { findings, stats } = await auditFaction(faction, { addons, frames });
    findings.push(...(await staleness(faction, { addons })));
    const aggregate = await aggregateGuides(faction, addons);
    findings.push(
      ...[
        ...questChoice(
          aggregate,
          faction,
          await readForeverFacts(join(repoRoot, 'data', 'forever', 'store')),
        ),
        ...questOrder(aggregate),
      ].map((r) => ({ ...r, source: 'aggregate' })),
    );
    const settled = settle(
      findings,
      questieIndex(join(repoRoot, 'data', 'quests', faction)),
      frames,
    );
    const list = misdirecting(settled);
    stats.guideOnly = settled.length - list.length;
    stats.byKind = {};
    for (const r of list) {
      const k = `${r.source}:${r.kind}${r.wrong ? `:${r.wrong}` : ''}`;
      stats.byKind[k] = (stats.byKind[k] ?? 0) + 1;
    }
    total += list.length;
    writeFileSync(join(outDir, `${faction}.json`), JSON.stringify(list, null, 1));
    const knownFile = join(repoRoot, 'tests', 'fixtures', 'route-audit', `${faction}.known.json`);
    if (values.known) writes.push([knownFile, [...new Set(list.map(findingKey))].sort()]);
    else if (values['known-holds']) {
      const merged = mergeHolds(
        JSON.parse(readFileSync(knownFile, 'utf8')).known,
        new Set(list.map(findingKey)),
      );
      if (merged.added.length || merged.removed.length) writes.push([knownFile, merged.known]);
      for (const k of merged.added) changes.push(`held-added ${faction} ${k}`);
      for (const k of merged.removed) changes.push(`held-removed ${faction} ${k}`);
    }
    if (values.json) continue;
    console.log(
      `${faction}: steps=${stats.steps} quest elements=${stats.elements} aimed=${stats.aimed} errors=${stats.errors} misdirecting=${list.length} ${JSON.stringify(stats.byKind)} guide-only=${stats.guideOnly} -> ${join(outDir, `${faction}.json`)}`,
    );
  }
  for (const [file, known] of writes) {
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(
      file,
      `${JSON.stringify({ licence: 'synthetic', known }, null, 1)}
`,
    );
  }
  for (const line of changes) console.log(line);
  process.exitCode = total && !values['known-holds'] ? 1 : 0;
}

if (process.argv[1]?.endsWith('route-audit.mjs')) await main();
