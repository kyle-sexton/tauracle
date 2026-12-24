import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { createEngine, globalAsJson } from "../../tools/lua.mjs";
import { defaultFrames, toLua } from "../../tools/route-audit.mjs";
import { clientMaps, MISSING_MAPS } from "../client-maps.mjs";

const root = join(import.meta.dirname, "..", "..");
const at = (...p) => join(root, ...p);
const FILES = [
  "Core/Boot.lua",
  "Generated/Plan.lua",
  "Core/Facade.lua",
  "Core/ClientApi/Base.lua",
  "Core/ClientApi/Map.lua",
  "Core/ClientApi/Quests.lua",
  "Core/ClientApi/Frames.lua",
  "Core/ClientApi/Travel.lua",
  "Core/Events.lua",
  "Core/CombatQueue.lua",
  "Kernel/Provenance.lua",
  "Kernel/Journal.lua",
  "Kernel/Plan.lua",
  "Kernel/Settings.lua",
  "Kernel/Features.lua",
  "Kernel/Notices.lua",
  "Kernel/SourceRegistry.lua",
  "Adapters/Settings/Memory.lua",
  "Display/MapPins.lua",
  "Display/RouteLine.lua",
  "Display/Arrow.lua",
  "Sources/Quests/Port.lua",
  "Sources/RestedXP/Adapter.lua",
  "Sources/RestedXP/Travel.lua",
  "Sources/NextStep/Data.lua",
  "Sources/NextStep/Adapter.lua",
  "Sources/TauracleData/Adapter.lua",
  "Sources/TauracleData/World.lua",
  "Sources/TauracleData/Quests.lua",
  "Features/Quests/Options.lua",
  "Features/Quests/Rules.lua",
  "Features/Quests/Spots.lua",
  "Features/Route/Options.lua",
  "Features/Route/Filter.lua",
  "Features/Route/Port.lua",
  "Features/Route/Walk.lua",
  "Features/Route/StopRules.lua",
  "Features/Route/Guide.lua",
  "Features/Route/State.lua",
  "Features/Route/Trips.lua",
  "Features/Route/Aim.lua",
  "Features/Route/Stops.lua",
  "Features/Route/View.lua",
  "Features/Route/Service.lua",
  "Features/Travel/Flights.lua",
  "Features/Automation/Options.lua",
  "Features/Training/Options.lua",
].map((f) => `addon/Tauracle/${f}`);
const DATA = ["Begin.lua", "Zones.lua", "Mobs.lua", "Travel.lua", "Quests.lua", "End.lua"].map(
  (f) => `addon/Tauracle_Data/${f}`,
);

const route = (faction) => [
  `addon/Tauracle_Route${faction}/Route.lua`,
  `addon/Tauracle_Route${faction}/Aggregate.lua`,
];
export const missing = (faction = "Horde") =>
  [...FILES, ...DATA, ...route(faction)]
    .map((f) => at(f))
    .filter((f) => !existsSync(f))
    .concat(MISSING_MAPS);

function maps() {
  const { maps: sizes, names } = clientMaps();
  const frames = defaultFrames();
  return Object.fromEntries(
    Object.entries(sizes).map(([id, [w, h, left, top, inst]]) => [
      id,
      { left, top, w, h, inst, type: frames.map(Number(id)).type, name: names[id] },
    ]),
  );
}

export async function harness(faction = "Horde", { patch } = {}) {
  const lua = await createEngine();
  await lua.doString("__ns = {}");
  await lua.doString(`__faction = ${JSON.stringify(faction)}; __maps = ${toLua(maps())}`);
  const load = async (file, src, args) => {
    lua.global.set("__src", src);
    await lua.doString(`assert(load(__src, "@${file}"))(${args}); __src = nil`);
  };
  const read = (f) => readFileSync(at(f), "utf8");
  for (const f of DATA) await load(f, read(f), '"Tauracle_Data", {}');
  for (const f of FILES) await load(f, patch ? patch(f, read(f)) : read(f), '"Tauracle", __ns');
  for (const f of route(faction)) await load(f, read(f), '"x", __ns');
  await load("harness.lua", readFileSync(join(import.meta.dirname, "harness.lua"), "utf8"), "");
  return {
    async run(code) {
      await lua.doString(`__out = nil; ${code}`);
      return globalAsJson(lua, "__out");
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
