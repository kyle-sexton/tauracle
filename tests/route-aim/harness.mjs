import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../../tools/lua.mjs';

const root = join(import.meta.dirname, '..', '..');
const at = (...p) => join(root, ...p);
const CACHE = at('data/web-cache/.raw/wago.tools');
const ASSIGN = join(CACHE, 'db2_UiMapAssignment_csv_build=1.60.1.71309.html');
const UIMAP = join(CACHE, 'db2_UiMap_csv_build=1.60.1.71309.html');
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
  'Sources/RestedXP/Adapter.lua',
  'Sources/RestedXP/Travel.lua',
  'Sources/NextStep/Data.lua',
  'Sources/NextStep/Adapter.lua',
  'Sources/TauracleData/Adapter.lua',
  'Sources/TauracleData/World.lua',
  'Sources/TauracleData/Quests.lua',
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
  'Features/Training/Options.lua',
].map((f) => `addon/Tauracle/${f}`);
const DATA = ['Begin.lua', 'Zones.lua', 'Mobs.lua', 'Travel.lua', 'Quests.lua', 'End.lua'].map(
  (f) => `addon/Tauracle_Data/${f}`,
);

const route = (faction) => [
  `addon/Tauracle_Route${faction}/Route.lua`,
  `addon/Tauracle_Route${faction}/Aggregate.lua`,
];
export const missing = (faction = 'Horde') =>
  [ASSIGN, UIMAP, ...FILES, ...DATA, ...route(faction)]
    .map((f) => (f.includes(':') ? f : at(f)))
    .filter((f) => !existsSync(f));

const rows = (file) => {
  const lines = readFileSync(file, 'utf8').split(/\r?\n/);
  const start = lines.findIndex((l) => /^[A-Za-z_]+[A-Za-z0-9_]*,/.test(l) && l.includes('ID'));
  const head = lines[start].split(',');
  return lines
    .slice(start + 1)
    .filter(Boolean)
    .map((l) => Object.fromEntries(l.split(',').map((v, i) => [head[i], v])));
};

function maps() {
  const types = new Map(
    rows(UIMAP).map((r) => [Number(r.ID), { type: Number(r.Type), name: r.Name_lang }]),
  );
  const out = {};
  for (const r of rows(ASSIGN)) {
    const id = Number(r.UiMapID);
    if (out[id] || Number(r.UiMin_0) !== 0 || Number(r.UiMax_0) !== 1) continue;
    const [minX, minY, maxX, maxY] = [r.Region_0, r.Region_1, r.Region_3, r.Region_4].map(Number);
    out[id] = {
      left: maxY,
      top: maxX,
      w: maxY - minY,
      h: maxX - minX,
      inst: Number(r.MapID),
      ...types.get(id),
    };
  }
  return out;
}

const toLua = (v) => {
  if (v === null || v === undefined) return 'nil';
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
};

export async function harness(faction = 'Horde', { patch } = {}) {
  const lua = await createEngine();
  await lua.doString('__ns = {}');
  await lua.doString(`__faction = ${JSON.stringify(faction)}; __maps = ${toLua(maps())}`);
  for (const f of DATA) {
    lua.global.set('__src', readFileSync(at(f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle_Data", {})`);
  }
  for (const f of FILES) {
    let src = readFileSync(at(f), 'utf8');
    if (patch) src = patch(f, src);
    lua.global.set('__src', src);
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __ns)`);
  }
  for (const f of route(faction)) {
    lua.global.set('__src', readFileSync(at(f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("x", __ns)`);
  }
  lua.global.set('__src', readFileSync(join(import.meta.dirname, 'harness.lua'), 'utf8'));
  await lua.doString('assert(load(__src, "@harness.lua"))(); __src = nil');
  return {
    async run(code) {
      await lua.doString(`__out = nil; ${code}`);
      return globalAsJson(lua, '__out');
    },
    probe(id, opts = {}) {
      return this.run(`__out = H.probe(${JSON.stringify(id)}, ${toLua(opts)})`);
    },
    train(id, opts = {}) {
      return this.run(`__out = H.train(${JSON.stringify(id)}, ${toLua(opts)})`);
    },
    close() {
      lua.global.close();
    },
  };
}
