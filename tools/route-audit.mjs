import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, defaultStoreDir, repoRoot } from "./config.mjs";
import { luaString } from "./data/literal.mjs";
import { installedFrames } from "./forever/frames.mjs";
import { createEngine, globalAsJson, readGlobals } from "./lua.mjs";
import { byCodeUnit } from "./order.mjs";
import { printLine } from "./print.mjs";
import { factionRaces, RACES } from "./races.mjs";
import { readPlainFile, replacePlainFiles } from "./refresh/plain-files.mjs";
import {
  aggregateModel,
  aggregateTables,
  buildAggregate,
  compileInstalled,
  factionAggregateLua,
  factionRouteLua,
  foreverWithReputation,
  installedAddons,
  questOrderFaults,
  readArrowQuestData,
  readForeverFacts,
  readQuestData,
} from "./route.mjs";

const NPC_YARDS = 40;
const OBJECTIVE_YARDS = 250;
const CROSSING_YARDS = 150;

const ADDON_FILES = [
  "Core/Boot.lua",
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
  "Generated/Plan.lua",
  "Sources/Quests/Port.lua",
  "Sources/RestedXP/Travel.lua",
  "Sources/NextStep/Data.lua",
  "Sources/NextStep/Adapter.lua",
  "Sources/TauracleData/Adapter.lua",
  "Sources/TauracleData/World.lua",
  "Sources/TauracleData/Quests.lua",
  "Features/Quests/Options.lua",
  "Features/Quests/Rules.lua",
  "Features/Quests/Objectives.lua",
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
  "Features/Survival/Options.lua",
  "Features/Survival/Threat.lua",
  "Features/Survival/Holds.lua",
];
const DATA_FILES = ["Begin.lua", "Zones.lua", "Mobs.lua", "Travel.lua", "Quests.lua", "End.lua"];

export const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(",")}}`;
  if (v && typeof v === "object")
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^-?\d+$/.test(k) ? k : luaString(k)}]=${toLua(x)}`)
      .join(",")}}`;
  return v === null || v === undefined ? "nil" : typeof v === "string" ? luaString(v) : String(v);
};

export const defaultFrames = () => installedFrames();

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

function addQuestieNpc(npcs, n) {
  const had = npcs.get(n.id) ?? npcs.set(n.id, []).get(n.id);
  had.push(...(n.points ?? []));
  for (const line of n.paths ?? [])
    had.push(...(line.points ?? []).map(([x, y]) => ({ uiMapId: line.uiMapId, x, y })));
}

export function questieIndex(dir) {
  const npcs = new Map();
  const quests = new Map();
  if (!existsSync(dir)) return { npcs, quests };
  for (const f of readdirSync(dir).filter((x) => x.endsWith(".json"))) {
    const data = JSON.parse(readFileSync(join(dir, f), "utf8"));
    for (const n of data.npcs ?? []) addQuestieNpc(npcs, n);
    for (const q of data.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
  }
  return { npcs, quests };
}

const yards = (a, b) => (a && b && a.inst === b.inst ? Math.hypot(a.x - b.x, a.y - b.y) : null);

function objectiveIndexFor(objs, finding) {
  const index = finding.onlyObjective ?? finding.objective;
  if (!finding.objectiveKind) return index;
  const same = objs.findIndex(
    (o) => o.kind === finding.objectiveKind && (o.id ?? null) === (finding.objectiveId ?? null),
  );
  return same >= 0 ? same + 1 : index;
}

function objectivePointsForFinding(q, finding) {
  const index = finding.onlyObjective ?? finding.objective;
  const objs = q?.objectives ?? [];
  const at = objectiveIndexFor(objs, finding);
  const main = objs.flatMap((o, i) => (!at || at === i + 1 ? (o.points ?? []) : []));
  const extra = (q?.extraObjectives ?? []).flatMap((o) =>
    !index || o.index === index ? (o.points ?? []) : [],
  );
  return [...main, ...extra];
}

function findingPoints(finding, questie) {
  if (finding.kind.startsWith("giver-off"))
    return (finding.npcIds ?? []).flatMap((id) => questie.npcs.get(id) ?? []);
  if (finding.kind.startsWith("objective-off"))
    return objectivePointsForFinding(questie.quests.get(finding.questId), finding);
  return [];
}

export function majority(finding, questie, frames, limit) {
  const worlds = findingPoints(finding, questie)
    .map((p) => frames.toWorld(p.uiMapId, p.x, p.y))
    .filter(Boolean);
  const near = (w) => worlds.some((p) => (yards(p, w) ?? Number.POSITIVE_INFINITY) <= limit);
  const withGuide = near(finding.nearWorld);
  const withData = near(finding.dataWorld);
  if (withGuide && !withData) return "data";
  if (withData && !withGuide) return "guide";
  return "split";
}

const LIMIT = { "giver-off": NPC_YARDS, "objective-off": OBJECTIVE_YARDS };

function questiePlaces(finding, questie) {
  const q = questie.quests.get(finding.questId);
  if (!q) return [];
  if (finding.element === "accept" || finding.element === "turnin") {
    const accept = finding.element === "accept";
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
    if (r.kind === "no-arrow" && r.unplaced)
      return questiePlaces(r, questie).length ? r : { ...r, wrong: "nowhere" };
    return r.source === "route" && LIMIT[r.kind]
      ? { ...r, wrong: majority(r, questie, frames, LIMIT[r.kind]) }
      : r;
  });
}

export async function aggregateInputs(
  faction,
  { addons = addonRoot, store = defaultStoreDir, reputation = true } = {},
) {
  return {
    maps: { [faction]: await readArrowQuestData(join(addons, "Tauracle_Data"), faction) },
    ...(await aggregateTables(addons)),
    forever: reputation
      ? await foreverWithReputation(store, [faction])
      : await readForeverFacts(store),
  };
}

async function rebuiltAggregate(faction, { addons = addonRoot, store = defaultStoreDir } = {}) {
  const built = buildAggregate({
    ...(await aggregateInputs(faction, { addons, store })),
    model: await aggregateModel(join(addons, "Tauracle")),
    frames: defaultFrames(),
  });
  return factionAggregateLua(built, faction);
}

export async function staleness(
  faction,
  {
    addons = addonRoot,
    wowAddons = installedAddons(),
    shipped = (f) => readFileSync(f, "utf8"),
  } = {},
) {
  const out = [];
  const file = (name) => join(addons, `Tauracle_Route${faction}`, name);
  if ((await rebuiltAggregate(faction, { addons })) !== shipped(file("Aggregate.lua")))
    out.push({ kind: "stale", source: "aggregate", file: file("Aggregate.lua") });
  if (wowAddons) {
    const compiled = compileInstalled(wowAddons, readQuestData(join(repoRoot, "data", "quests")));
    if (factionRouteLua(compiled, faction) !== shipped(file("Route.lua")))
      out.push({ kind: "stale", source: "route", file: file("Route.lua") });
  }
  return out;
}

async function load(lua, file, chunk, args) {
  lua.global.set("__src", readFileSync(file, "utf8"));
  await lua.doString(`assert(load(__src, ${JSON.stringify(`@${chunk}`)}))(${args}); __src = nil`);
}

function assertAuditFiles(addons, faction, aggregate, routes) {
  if (routes) return;
  const dataAddon = join(addons, "Tauracle_Data");
  const routeDir = join(addons, `Tauracle_Route${faction}`);
  const need = [
    join(routeDir, "Route.lua"),
    ...(aggregate ? [join(routeDir, "Aggregate.lua")] : []),
    join(dataAddon, "Quests.lua"),
    join(addons, "Tauracle", "Generated", "Plan.lua"),
  ];
  for (const f of need)
    if (!existsSync(f))
      throw new Error(
        `missing ${f} (node tools/route.mjs [--aggregate], tools/data.mjs, tools/plan.mjs)`,
      );
}

async function loadAuditRoutes(lua, routeDir, faction, { routes, aggregate }) {
  await lua.doString("__routes = {}; __scratch = {}; __arrows = {}");
  const routeFiles = routes || aggregate ? ["Route.lua", "Aggregate.lua"] : ["Route.lua"];
  for (const f of routeFiles)
    if (existsSync(join(routeDir, f)))
      await load(lua, join(routeDir, f), `Tauracle_Route${faction}/${f}`, '"x", __scratch');
  const aggregateGuidesLua = `__scratch.GeneratedAggregate.factions[${JSON.stringify(faction)}]`;
  await lua.doString(
    `__arrows = { route = __scratch.GeneratedRoute and __scratch.GeneratedRoute.guides, aggregate = __scratch.GeneratedAggregate and ${aggregateGuidesLua} }`,
  );
  const shipped = [
    '{ source = "route", guides = __scratch.GeneratedRoute.guides }',
    ...(aggregate ? [`{ source = "aggregate", guides = ${aggregateGuidesLua} }`] : []),
  ];
  await lua.doString(`__routes = ${routes || `{ ${shipped.join(", ")} }`}`);
}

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
      "missing the client map frames: data/forever/out/db2/manifest.json and its UiMap and UiMapAssignment CSVs in the raw web cache (node tools/forever/db2.mjs)",
    );
  assertAuditFiles(addons, faction, aggregate, routes);
  const dataAddon = join(addons, "Tauracle_Data");
  const routeDir = join(addons, `Tauracle_Route${faction}`);
  const lua = await createEngine();
  try {
    await lua.doString("__addon_ns = {}");
    for (const f of DATA_FILES)
      await load(lua, join(dataAddon, f), `Tauracle_Data/${f}`, '"Tauracle_Data", {}');
    for (const f of ADDON_FILES)
      await load(lua, join(addons, "Tauracle", f), `Tauracle/${f}`, '"Tauracle", __addon_ns');
    await loadAuditRoutes(lua, routeDir, faction, { routes, aggregate });
    const raceTokens = RACES.filter(([, , f]) => f === faction).map(([, , , token]) => token);
    await lua.doString(
      `__frames = ${framesLua(frames)}; __faction = ${JSON.stringify(faction)}; __races = ${toLua(raceTokens)}`,
    );
    await lua.doString(
      `__limits = { npc = ${NPC_YARDS}, objective = ${OBJECTIVE_YARDS}, crossing = ${CROSSING_YARDS} }`,
    );
    await lua.doString(`__fixture = ${fixture ? `function(ns) ${fixture}\nend` : "nil"}`);
    lua.global.set("__factionRaces", factionRaces(faction));
    lua.global.set("__knownRaces", factionRaces("Alliance") + factionRaces("Horde"));
    lua.global.set("__threat", threat);
    lua.global.set("__envOnly", Boolean(afterLoad));
    await load(lua, join(repoRoot, "tools", "route-audit.lua"), "tools/route-audit.lua", "");
    if (afterLoad)
      return await afterLoad(lua, (file, chunk) =>
        load(lua, file, chunk, '"Tauracle", __addon_ns'),
      );
    const result = await globalAsJson(lua, "__audit");
    if (!Array.isArray(result.findings)) result.findings = [];
    return result;
  } finally {
    lua.global.close();
  }
}

function questChoiceKind(f, letter) {
  if (f.seasonal) return "quest-event";
  if (f.absent) return "quest-unwitnessed";
  if (["A", "H"].includes(f.faction) && f.faction !== letter) return "quest-faction-store";
  return null;
}

function collectGuideChoices(guide, gi, letter, facts) {
  const out = [];
  for (let si = 0; si < guide.steps.length; si++) {
    for (const e of guide.steps[si].elements) {
      if (e.kind !== "accept" || !e.questId) continue;
      const f = facts.quests.get(e.questId) ?? {};
      const kind = questChoiceKind(f, letter);
      if (kind)
        out.push({
          kind,
          guide: guide.name ?? guide.variant,
          gi: gi + 1,
          step: si + 1,
          element: "accept",
          questId: e.questId,
          storeFaction: f.faction,
        });
    }
  }
  return out;
}

export function questChoice(guides, faction, facts) {
  const letter = faction === "Horde" ? "H" : "A";
  return guides.flatMap((guide, gi) => collectGuideChoices(guide, gi, letter, facts));
}

export const questOrder = (guides) =>
  questOrderFaults(guides).map((f) => ({
    kind: "quest-order",
    guide: f.guide,
    step: f.step,
    element: f.element,
    questId: f.questId,
    after: f.after,
  }));

export async function aggregateGuides(faction, addons = addonRoot) {
  const src = readFileSync(join(addons, `Tauracle_Route${faction}`, "Aggregate.lua"), "utf8");
  const { ns } = await readGlobals(
    `ns = {}
assert(load([==[${src}]==]))("Tauracle_Route${faction}", ns)`,
    ["ns"],
  );
  return ns.GeneratedAggregate.factions[faction] ?? [];
}

export const findingKey = (r) =>
  [
    r.source,
    r.kind,
    r.wrong ?? "",
    r.guide ?? "",
    r.questId ?? "",
    r.element ?? "",
    r.onlyObjective ?? r.objective ?? "",
  ].join("|");

export const misdirecting = (settled) =>
  settled.filter((r) => r.wrong !== "guide" && r.wrong !== "nowhere");

export const isHeldAccept = (key) => key.split("|")[1] === "accept-held";

export function mergeHolds(known, found) {
  const keep = known.filter((k) => !isHeldAccept(k) || found.has(k));
  const added = [...found].filter((k) => isHeldAccept(k) && !known.includes(k)).sort(byCodeUnit);
  const removed = known.filter((k) => isHeldAccept(k) && !found.has(k)).sort();
  return { known: [...new Set([...keep, ...added])].sort(byCodeUnit), added, removed };
}

export const knownPath = (faction) => `tests/fixtures/route-audit/${faction}.known.json`;

export const writeKnownLists = (root, lists) =>
  replacePlainFiles(
    root,
    lists.map(({ faction, was, known }) => ({
      path: knownPath(faction),
      was,
      now: Buffer.from(`${JSON.stringify({ licence: "synthetic", known }, null, 1)}\n`),
    })),
  );

function countFindingsByKind(list) {
  const byKind = {};
  for (const r of list) {
    const k = `${r.source}:${r.kind}${r.wrong ? `:${r.wrong}` : ""}`;
    byKind[k] = (byKind[k] ?? 0) + 1;
  }
  return byKind;
}

function recordKnownUpdate(faction, found, values, writes, changes) {
  const was = readPlainFile(repoRoot, knownPath(faction));
  if (values.known) {
    writes.push({ faction, was, known: [...found].sort(byCodeUnit) });
    return;
  }
  if (!values["known-holds"]) return;
  if (!was) throw new Error(`missing ${knownPath(faction)}`);
  const merged = mergeHolds(JSON.parse(was.toString()).known, found);
  if (merged.added.length || merged.removed.length)
    writes.push({ faction, was, known: merged.known });
  for (const k of merged.added) changes.push(`held-added ${faction} ${k}`);
  for (const k of merged.removed) changes.push(`held-removed ${faction} ${k}`);
}

async function runFactionAudit(
  faction,
  { addons, frames, facts, outDir, values, writes, changes },
) {
  const { findings, stats } = await auditFaction(faction, { addons, frames });
  findings.push(...(await staleness(faction, { addons })));
  const aggregate = await aggregateGuides(faction, addons);
  findings.push(
    ...[...questChoice(aggregate, faction, facts), ...questOrder(aggregate)].map((r) => ({
      ...r,
      source: "aggregate",
    })),
  );
  const settled = settle(findings, questieIndex(join(repoRoot, "data", "quests", faction)), frames);
  const list = misdirecting(settled);
  stats.guideOnly = settled.length - list.length;
  stats.byKind = countFindingsByKind(list);
  writeFileSync(join(outDir, `${faction}.json`), JSON.stringify(list, null, 1));
  recordKnownUpdate(faction, new Set(list.map(findingKey)), values, writes, changes);
  if (!values.json)
    printLine(
      `${faction}: steps=${stats.steps} quest elements=${stats.elements} aimed=${stats.aimed} errors=${stats.errors} misdirecting=${list.length} ${JSON.stringify(stats.byKind)} guide-only=${stats.guideOnly} -> ${join(outDir, `${faction}.json`)}`,
    );
  return list.length;
}

async function main() {
  const { values } = parseArgs({
    options: {
      faction: { type: "string" },
      addons: { type: "string" },
      out: { type: "string" },
      json: { type: "boolean" },
      known: { type: "boolean" },
      "known-holds": { type: "boolean" },
    },
  });
  const factions = values.faction ? [values.faction] : ["Alliance", "Horde"];
  const addons = values.addons ?? addonRoot;
  const outDir = values.out ?? join(repoRoot, ".work", "route-audit");
  mkdirSync(outDir, { recursive: true });
  const frames = defaultFrames();
  const facts = await readForeverFacts(defaultStoreDir);
  let total = 0;
  const writes = [];
  const changes = [];
  for (const faction of factions)
    total += await runFactionAudit(faction, {
      addons,
      frames,
      facts,
      outDir,
      values,
      writes,
      changes,
    });
  writeKnownLists(repoRoot, writes);
  for (const line of changes) printLine(line);
  process.exitCode = total && !values["known-holds"] ? 1 : 0;
}

if (import.meta.main) await main();
