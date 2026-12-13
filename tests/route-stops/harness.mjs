import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../../tools/lua.mjs';
import { loadConfig } from '../../tools/config.mjs';

const root = join(import.meta.dirname, '..', '..');
const at = (...p) => join(root, ...p);

const FILES = [
  'Core/Boot.lua', 'Generated/Plan.lua', 'Core/Facade.lua', 'Core/ClientApi/Base.lua',
  'Core/ClientApi/Map.lua', 'Core/ClientApi/Quests.lua', 'Core/ClientApi/Frames.lua', 'Core/ClientApi/Travel.lua', 'Core/Events.lua',
  'Core/CombatQueue.lua', 'Kernel/Provenance.lua', 'Kernel/Journal.lua', 'Kernel/Plan.lua', 'Kernel/Settings.lua', 'Kernel/Features.lua',
  'Kernel/Notices.lua', 'Kernel/SourceRegistry.lua', 'Adapters/Settings/Memory.lua', 'Display/MapPins.lua', 'Display/RouteLine.lua',
  'Display/Arrow.lua', 'Sources/Quests/Port.lua', 'Sources/RestedXP/Travel.lua', 'Sources/NextStep/Data.lua', 'Sources/NextStep/Adapter.lua',
  'Sources/TauracleData/Adapter.lua', 'Sources/TauracleData/World.lua', 'Sources/TauracleData/Quests.lua', 'Sources/Aggregate/Adapter.lua',
  'Features/Quests/Options.lua', 'Features/Quests/Rules.lua', 'Features/Quests/Spots.lua', 'Features/Route/Options.lua',
  'Features/Survival/Options.lua', 'Features/Survival/Threat.lua', 'Features/Survival/Holds.lua',
  'Features/Route/Filter.lua', 'Features/Route/Port.lua', 'Features/Route/Guide.lua', 'Features/Route/Fill.lua', 'Features/Route/Pace.lua',
  'Features/Route/Service.lua',
  'Features/Travel/Flights.lua', 'Features/Automation/Options.lua',
].map((f) => `addon/Tauracle/${f}`);
const DATA_FILES = ['Begin.lua', 'Zones.lua', 'Travel.lua', 'Quests.lua', 'Mobs.lua', 'End.lua'].map((f) => `addon/Tauracle_Data/${f}`);
const ROUTE = ['Route.lua', 'Aggregate.lua'].map((f) => `addon/Tauracle_RouteHorde/${f}`);

const wowRoot = (() => {
  try { return loadConfig().wowRoot; } catch { return null; }
})();
const mapFile = wowRoot && join(wowRoot, 'Interface/AddOns/RXPGuides/DB/cata/db.lua');

export const missing = [...DATA_FILES, ...ROUTE, 'addon/Tauracle/Generated/Plan.lua'].map((f) => at(f))
  .concat([mapFile ?? 'wowRoot']).filter((f) => !existsSync(f));

export const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).map(([k, x]) => `[${/^-?\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`).join(',')}}`;
  return v === null || v === undefined ? 'nil' : typeof v === 'string' ? JSON.stringify(v) : String(v);
};

const mapData = (source) => {
  const out = {};
  for (const m of source.matchAll(/\{\s*(-?[\d.]+), -- \[1\]\s*(-?[\d.]+), -- \[2\]\s*(-?[\d.]+), -- \[3\]\s*(-?[\d.]+), -- \[4\][^}]*?\["name"\] = "([^"]+)",\s*\["instance"\] = (\d+),/g)) {
    out[m[5]] ??= [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4]), Number(m[6])];
  }
  return out;
};

const fixture = (name) => JSON.parse(readFileSync(at('tests/fixtures/route', name), 'utf8'));

export async function harness() {
  const lua = await createEngine();
  const load = async (file, name, ns) => {
    lua.global.set('__src', readFileSync(at(file), 'utf8'));
    await lua.doString(`assert(load(__src, ${JSON.stringify('@' + file)}))(${JSON.stringify(name)}, ${ns}); __src = nil`);
  };
  await lua.doString('__addon_ns = {}');
  for (const file of DATA_FILES) await load(file, 'Tauracle_Data', '{}');
  for (const file of FILES) await load(file, 'Tauracle', '__addon_ns');
  for (const [file, global] of [[ROUTE[0], 'GeneratedRoute'], [ROUTE[1], 'GeneratedAggregate']]) {
    lua.global.set('__src', readFileSync(at(file), 'utf8'));
    await lua.doString(`local s = {}; assert(load(__src, "@${file}"))("Tauracle_RouteHorde", s); __addon_ns.${global} = s.${global}; __src = nil`);
  }
  await lua.doString('__zr = TauracleData.zones');
  const zones = await globalAsJson(lua, '__zr');
  const byName = mapData(readFileSync(mapFile, 'utf8'));
  const maps = {}, names = {};
  const rows = Object.values(zones).sort((a, b) => (a[1] === 0 ? 0 : 1) - (b[1] === 0 ? 0 : 1));
  for (const row of rows) {
    if (row[0] && row[4] && !names[row[0]]) names[row[0]] = row[4];
    if (row[0] && row[4] && byName[row[4]] && !maps[row[0]]) maps[row[0]] = byName[row[4]];
  }
  if (byName.Kalimdor) maps[1414] = byName.Kalimdor;
  await lua.doString(`__maps = ${toLua(maps)}; __names = ${toLua(names)}; __flights = ${toLua(fixture('turok-flights.json').flights)}`);
  lua.global.set('__src', readFileSync(join(import.meta.dirname, 'harness.lua'), 'utf8'));
  await lua.doString('assert(load(__src, "@tests/route-stops/harness.lua"))(); __src = nil');
  return {
    lua,
    async run(scenario) {
      await lua.doString(`__result = __run(${toLua(scenario)})`);
      return globalAsJson(lua, '__result');
    },
    async assess(questId, level, mode = 'fast') {
      await lua.doString(`__assessed = __assess(${questId}, ${level}, ${JSON.stringify(mode)})`);
      return globalAsJson(lua, '__assessed');
    },
    async element(kind, questId, level) {
      await lua.doString(`__elemented = __element(${JSON.stringify(kind)}, ${questId}, ${level})`);
      return globalAsJson(lua, '__elemented');
    },
    close() { lua.global.close(); },
  };
}

export function turokLog(name) {
  const f = fixture(name);
  return { fixture: f, log: f.quests.map((q) => ({ id: q.id, complete: q.complete === true, objectives: q.objectives })) };
}
