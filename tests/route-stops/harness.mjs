import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../../tools/lua.mjs';
import { clientMaps, MISSING_MAPS } from '../client-maps.mjs';

const root = join(import.meta.dirname, '..', '..');
const at = (...p) => join(root, ...p);

const FILES = [
  'Core/Boot.lua',
  'Generated/Plan.lua',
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
  'Sources/Quests/Port.lua',
  'Sources/RestedXP/Travel.lua',
  'Sources/NextStep/Data.lua',
  'Sources/NextStep/Adapter.lua',
  'Sources/TauracleData/Adapter.lua',
  'Sources/TauracleData/World.lua',
  'Sources/TauracleData/Quests.lua',
  'Sources/Aggregate/Adapter.lua',
  'Features/Quests/Options.lua',
  'Features/Quests/Rules.lua',
  'Features/Quests/Spots.lua',
  'Features/Route/Options.lua',
  'Features/Survival/Options.lua',
  'Features/Survival/Threat.lua',
  'Features/Survival/Holds.lua',
  'Features/Route/Filter.lua',
  'Features/Route/Port.lua',
  'Features/Route/Guide.lua',
  'Features/Route/Fill.lua',
  'Features/Route/Pace.lua',
  'Features/Route/Service.lua',
  'Features/Travel/Flights.lua',
  'Features/Automation/Options.lua',
].map((f) => `addon/Tauracle/${f}`);
const DATA_FILES = [
  'Begin.lua',
  'Zones.lua',
  'Travel.lua',
  'Quests.lua',
  'Mobs.lua',
  'End.lua',
].map((f) => `addon/Tauracle_Data/${f}`);
const ROUTE = ['Route.lua', 'Aggregate.lua'].map((f) => `addon/Tauracle_RouteHorde/${f}`);

export const missing = [...DATA_FILES, ...ROUTE, 'addon/Tauracle/Generated/Plan.lua']
  .map((f) => at(f))
  .filter((f) => !existsSync(f))
  .concat(MISSING_MAPS);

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

const fixture = (name) => JSON.parse(readFileSync(at('tests/fixtures/route', name), 'utf8'));

export async function harness() {
  const lua = await createEngine();
  const load = async (file, name, ns) => {
    lua.global.set('__src', readFileSync(at(file), 'utf8'));
    await lua.doString(
      `assert(load(__src, ${JSON.stringify(`@${file}`)}))(${JSON.stringify(name)}, ${ns}); __src = nil`,
    );
  };
  await lua.doString('__addon_ns = {}');
  for (const file of DATA_FILES) await load(file, 'Tauracle_Data', '{}');
  for (const file of FILES) await load(file, 'Tauracle', '__addon_ns');
  for (const [file, global] of [
    [ROUTE[0], 'GeneratedRoute'],
    [ROUTE[1], 'GeneratedAggregate'],
  ]) {
    lua.global.set('__src', readFileSync(at(file), 'utf8'));
    await lua.doString(
      `local s = {}; assert(load(__src, "@${file}"))("Tauracle_RouteHorde", s); __addon_ns.${global} = s.${global}; __src = nil`,
    );
  }
  const { maps, names } = clientMaps();
  await lua.doString(
    `__maps = ${toLua(maps)}; __names = ${toLua(names)}; __flights = ${toLua(fixture('turok-flights.json').flights)}`,
  );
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
    close() {
      lua.global.close();
    },
  };
}

export function turokLog(name) {
  const f = fixture(name);
  return {
    fixture: f,
    log: f.quests.map((q) => ({
      id: q.id,
      complete: q.complete === true,
      objectives: q.objectives,
    })),
  };
}
