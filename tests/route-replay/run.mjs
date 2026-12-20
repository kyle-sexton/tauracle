// Runs the route replay (replay.lua) for one faction; tests/route-replay.test.mjs asserts on what it leaves.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../../tools/lua.mjs';
import { clientMaps } from '../client-maps.mjs';

const root = join(import.meta.dirname, '..', '..');

const FILES = [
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
  'Sources/RestedXP/Travel.lua',
  'Sources/NextStep/Data.lua',
  'Sources/NextStep/Adapter.lua',
  'Sources/TauracleData/Adapter.lua',
  'Sources/TauracleData/World.lua',
  'Features/Quests/Options.lua',
  'Features/Quests/Rules.lua',
  'Features/Quests/Spots.lua',
  'Features/Route/Options.lua',
  'Features/Route/Filter.lua',
  'Features/Route/Port.lua',
  'Features/Route/Guide.lua',
  'Features/Route/Service.lua',
  'Features/Travel/Flights.lua',
  'Features/Automation/Options.lua',
].map((f) => `addon/Tauracle/${f}`);
const DATA_FILES = ['Begin.lua', 'Zones.lua', 'Travel.lua', 'End.lua'].map(
  (f) => `addon/Tauracle_Data/${f}`,
);

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

const same = (a, b) =>
  a.uiMapId === b.uiMapId && Math.abs(a.x - b.x) < 0.001 && Math.abs(a.y - b.y) < 0.001;
const OBJECTIVE_POINTS = 6;

/**
 * QuestieDB's quests and NPCs as the QuestSource port gives them, derived from data/quests/<faction> (tools/questie.mjs):
 * the dump holds where a quest starts and ends and the NPCs on each map, not who starts or ends it, so a quest's
 * starters and finishers are the NPCs standing on those points. Only the quests the route names (and those they wait
 * on); null without the dump.
 */
function questieFrom(dir, wanted) {
  if (!existsSync(dir)) return null;
  const quests = new Map(),
    npcs = new Map();
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    const map = JSON.parse(readFileSync(join(dir, f), 'utf8'));
    for (const q of map.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
    for (const n of map.npcs ?? []) {
      const had = npcs.get(n.id);
      if (had) had.points.push(...(n.points ?? []));
      else
        npcs.set(n.id, {
          id: n.id,
          name: n.name,
          friendly: n.friendly,
          points: [...(n.points ?? [])],
        });
    }
  }
  const byMap = new Map();
  for (const n of npcs.values())
    for (const p of n.points)
      (byMap.get(p.uiMapId) ?? byMap.set(p.uiMapId, []).get(p.uiMapId)).push(n);
  const standing = (points) => [
    ...new Set(
      (points ?? []).flatMap((p) =>
        (byMap.get(p.uiMapId) ?? [])
          .filter((n) => n.points.some((q) => same(p, q)))
          .map((n) => n.id),
      ),
    ),
  ];
  const ids = new Set(wanted);
  for (const id of wanted) {
    const q = quests.get(id);
    for (const p of [
      ...(q?.preQuestSingle ?? []),
      ...(q?.preQuestGroup ?? []),
      ...(q?.exclusiveTo ?? []),
    ])
      ids.add(p);
  }
  const outQuests = {},
    usedNpcs = new Set();
  for (const id of ids) {
    const q = quests.get(id);
    if (!q) continue;
    const starters = standing(q.starts),
      finishers = standing(q.ends);
    for (const n of [...starters, ...finishers]) usedNpcs.add(n);
    outQuests[id] = {
      id,
      name: q.name,
      requiredLevel: q.requiredLevel,
      starts: q.starts,
      ends: q.ends,
      starters,
      finishers,
      preQuestSingle: q.preQuestSingle,
      preQuestGroup: q.preQuestGroup,
      exclusiveTo: q.exclusiveTo,
      objectives: (q.objectives ?? []).map((o) => ({
        kind: o.kind,
        id: o.id,
        name: o.name,
        points: (o.points ?? []).slice(0, OBJECTIVE_POINTS),
      })),
      extraObjectives: [],
    };
  }
  const outNpcs = {};
  for (const id of usedNpcs) {
    const n = npcs.get(id);
    outNpcs[id] = { id, name: n.name, friendly: n.friendly, points: n.points.slice(0, 20) };
  }
  return { quests: outQuests, npcs: outNpcs };
}

/** The quest ids QuestieDB's copy holds: its baked TOC keys each quest's fields as `## X-Quest-<id>-<field>`. */
export function questieIds(toc) {
  const ids = new Set();
  for (const m of readFileSync(toc, 'utf8').matchAll(/^## X-Quest-(\d+)-/gm)) ids.add(Number(m[1]));
  return ids;
}

async function replay(faction, routeSource, extra) {
  const lua = await createEngine();
  try {
    await lua.doString('__addon_ns = {}');
    for (const file of [...DATA_FILES, ...FILES]) {
      lua.global.set('__src', readFileSync(at(file), 'utf8'));
      await lua.doString(
        `assert(load(__src, ${JSON.stringify(`@${file}`)}))("Tauracle", __addon_ns)`,
      );
    }
    lua.global.set('__src', routeSource);
    await lua.doString(
      `local scratch = {}; assert(load(__src, "@Route.lua"))("Tauracle_Route${faction}", scratch); __route = scratch.GeneratedRoute; __src = nil`,
    );
    await lua.doString(
      '__fitGuides = {}; for _, g in ipairs(__route.guides) do __fitGuides[#__fitGuides + 1] = g end',
    );
    if (extra.otherRoute) {
      lua.global.set('__src', extra.otherRoute);
      await lua.doString(
        'local scratch = {}; assert(load(__src, "@Other.lua"))("Other", scratch); for _, g in ipairs(scratch.GeneratedRoute.guides) do __fitGuides[#__fitGuides + 1] = g end; __src = nil',
      );
    }
    await lua.doString(`__faction = ${JSON.stringify(faction)}`);
    await lua.doString(`__zones = ${toLua(extra.zones)}`);
    await lua.doString(`__clientMaps = ${toLua(clientMaps()?.maps ?? {})}`);
    if (extra.questie) {
      await lua.doString(`__quests = ${toLua(extra.questie.quests)}`);
      await lua.doString(`__npcs = ${toLua(extra.questie.npcs)}`);
    }
    lua.global.set('__src', readFileSync(at('tests/route-replay/replay.lua'), 'utf8'));
    await lua.doString('assert(load(__src, "@tests/route-replay/replay.lua"))()');
    return await globalAsJson(lua, '__replay');
  } finally {
    lua.global.close();
  }
}

export const at = (...p) => join(root, ...p);
const routeFile = (faction) => at(`addon/Tauracle_Route${faction}/Route.lua`);
const ZONES = 'addon/Tauracle_Data/Zones.lua';

/** uiMapId -> name of each top-level area in Tauracle_Data's zone table (tools/data.mjs), the first by area id. */
export function zoneNames(source) {
  const names = {};
  for (const m of source.matchAll(/^\[\d+\]=\{(\d+),0,\d+,\d+,"((?:[^"\\]|\\.)*)"\},$/gm)) {
    if (m[1] !== '0' && !(m[1] in names)) names[m[1]] = m[2].replace(/\\(.)/g, '$1');
  }
  return names;
}

/** The files a faction's replay needs and lacks (git-ignored, machine-local). */
/** The machine-local (git-ignored) files one faction's replay reads. */
export function inputsFor(faction) {
  return [
    routeFile(faction),
    at(ZONES),
    at('addon/Tauracle_Data/Travel.lua'),
    at(`data/quests/${faction}`),
  ];
}

export function missingFor(faction) {
  return inputsFor(faction)
    .slice(0, 3)
    .filter((f) => !existsSync(f));
}

/** { result: __replay, wanted (the quest ids the route names), questie, ms } for one faction. */
export async function replayFaction(faction) {
  const source = readFileSync(routeFile(faction), 'utf8');
  const wanted = [...new Set([...source.matchAll(/questId=(\d+)/g)].map((m) => Number(m[1])))];
  const zones = zoneNames(readFileSync(at(ZONES), 'utf8'));
  const questie = questieFrom(at(`data/quests/${faction}`), wanted);
  const other = routeFile(faction === 'Horde' ? 'Alliance' : 'Horde');
  const otherRoute = existsSync(other) ? readFileSync(other, 'utf8') : null;
  const started = Date.now();
  const result = await replay(faction, source, { zones, questie, otherRoute });
  const taken = [
    ...new Set(
      [...source.matchAll(/kind="(?:accept|turnin)",questId=(\d+)/g)].map((m) => Number(m[1])),
    ),
  ];
  return { result, wanted, taken, questie, ms: Date.now() - started };
}
