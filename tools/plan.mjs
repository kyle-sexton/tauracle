import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, repoRoot } from "./config.mjs";
import { KEYWORDS } from "./data/literal.mjs";
import { handedStartItem } from "./data/quests.mjs";
import { readJson as readJsonIf } from "./forever/lib/jsonl.mjs";
import { readGlobals } from "./lua.mjs";
import { printLine } from "./print.mjs";

const WEAPON_SUBCLASS = {
  "One-Handed Axes": 0,
  "Two-Handed Axes": 1,
  Bows: 2,
  Guns: 3,
  "One-Handed Maces": 4,
  "Two-Handed Maces": 5,
  Polearms: 6,
  "One-Handed Swords": 7,
  "Two-Handed Swords": 8,
  Staves: 10,
  "Fist Weapons": 13,
  Daggers: 15,
  Thrown: 16,
  Crossbows: 18,
  Wands: 19,
};
const ARMOR_SUBCLASS = { Cloth: 1, Leather: 2, Mail: 3, Plate: 4, Shields: 6 };
const MISC_ARMOR = 0;
const RELIC = { DRUID: 8, PALADIN: 7, SHAMAN: 9 };
const CLASS_RANGED = { WARRIOR: ["Bows", "Guns", "Crossbows"] };
const CLASS_MELEE = {
  WARRIOR: [
    ["One-Handed Axes", "One-Handed Maces", "One-Handed Swords", "Fist Weapons", "Daggers"],
    ["Two-Handed Axes", "Two-Handed Maces", "Two-Handed Swords", "Polearms", "Staves"],
  ],
  PALADIN: [
    ["One-Handed Axes", "One-Handed Maces", "One-Handed Swords"],
    ["Two-Handed Axes", "Two-Handed Maces", "Two-Handed Swords", "Polearms"],
  ],
};
const heldAlike = (className, types) =>
  (CLASS_MELEE[className] ?? []).filter((held) => held.some((type) => types.includes(type))).flat();

const cite = (research, ids) =>
  [
    ...new Set(
      ids.flatMap((id) =>
        String(id ?? "")
          .split(",")
          .map((x) => x.trim()),
      ),
    ),
  ]
    .filter(Boolean)
    .map((id) => {
      const s = research.sources.find((x) => x.id === id);
      return s ? `${s.title} <${s.url}>` : id;
    });

const ITEMS_TOKEN = /\{(\??)(\w+):@(\w+)(?:\.(\w+))?\}/g;

export function expandItems(body, items) {
  return body.replace(ITEMS_TOKEN, (_, optional, kind, key, list) => {
    const ids = items?.[key]?.[list ?? "ids"];
    if (!Array.isArray(ids) || ids.length === 0)
      throw new Error(`unknown bar-roles items list: ${key}${list ? `.${list}` : ""}`);
    return `{${optional}${kind}:${ids.join("|")}}`;
  });
}

const MACRO_COMMANDS = [
  "#showtooltip",
  "/cast",
  "/use",
  "/equip",
  "/cancelform",
  "/startattack",
  "/stopcasting",
  "/petattack",
  "/petfollow",
  "/petpassive",
  "/petstopattack",
  "/petautocaston",
  "/petautocastoff",
];

export const strayCommand = (body) =>
  body
    .split(/[\r\n]/)
    .map((line) => line.trim().split(/\s/)[0])
    .find((word) => !MACRO_COMMANDS.includes(word));

const bodyOf = (name, body, items) => {
  const stray = strayCommand(body);
  if (stray !== undefined)
    throw new Error(`macro ${name}: ${stray} is not a command a macro may use`);
  return expandItems(body, items);
};

const modeOf = (name, items) => (over) =>
  over === "skip"
    ? over
    : Object.fromEntries(
        Object.entries(over)
          .filter(([k]) => ["body", "pages", "bar", "learnedAt"].includes(k))
          .map(([k, v]) => [k, k === "body" ? bodyOf(name, v, items) : v]),
      );

const macroOf =
  (items) =>
  ({ name, was, role, learnedAt, body, bar, pages, modes, key, icon, doneIcon }) => ({
    name,
    ...(was ? { was } : {}),
    role,
    learnedAt,
    body: bodyOf(name, body, items),
    ...(bar === undefined ? {} : { bar }),
    ...(pages ? { pages } : {}),
    ...(modes
      ? {
          modes: Object.fromEntries(
            Object.entries(modes).map(([k, v]) => [k, modeOf(name, items)(v)]),
          ),
        }
      : {}),
    ...(key ? { key } : {}),
    ...(icon ? { icon } : {}),
    ...(doneIcon ? { doneIcon } : {}),
  });

function buildUsableGear(research) {
  const types = research.weapons.map((w) => w.type).filter((type) => !/^General/.test(type));
  const weapons = [
    ...new Set([
      ...types,
      ...heldAlike(research.class, types),
      ...(CLASS_RANGED[research.class] ?? []),
    ]),
  ]
    .map((type) => {
      if (!(type in WEAPON_SUBCLASS)) throw new Error(`unknown weapon type: ${type}`);
      return WEAPON_SUBCLASS[type];
    })
    .sort((a, b) => a - b);
  const armor = [
    MISC_ARMOR,
    ...new Set(["Cloth", ...research.armor].map((a) => ARMOR_SUBCLASS[a])),
  ];
  if (RELIC[research.class] !== undefined) armor.push(RELIC[research.class]);
  return { armor: armor.sort((a, b) => a - b), weapons };
}

function buildPlanCitations({ research, shared, macros, common, buffs, buffsFrom }) {
  const citations = {
    scale: [
      "Pawn ClassicHawsJon.lua, Forever scales curated by HawsJon",
      ...cite(
        research,
        research.statPriority.map((s) => s.source),
      ),
    ],
    usable: cite(
      research,
      research.weapons.map((w) => w.source),
    ),
    talentBuild: cite(
      research,
      research.talents.map((t) => t.source),
    ),
    sourcePriority: [
      "design T4: one source per field until the audit finds a better one",
      "plan D16: RestedXP first, the aggregate route for every level RestedXP has no guide for",
    ],
  };
  if (macros.length)
    citations.macros = [
      ...cite(
        research,
        (research.macros ?? []).map((m) => m.source),
      ),
      ...(common.length
        ? cite(
            shared,
            common.map((m) => m.source),
          )
        : []),
    ];
  if (buffs)
    citations.buffs = cite(
      buffsFrom,
      buffs.map((b) => b.source),
    );
  if (research.comboPoints) citations.comboPoints = cite(research, [research.comboPoints.source]);
  return citations;
}

const formatBuff = ({ spells, names, self, modes }) => ({
  spells,
  names,
  ...(self ? { self } : {}),
  ...(modes ? { modes } : {}),
});

export function buildPlan(character, research, shared, items) {
  const own = shared?.classes?.[research.class] ?? {};
  const common = [
    ...(shared?.macros ?? []),
    ...(own.macros ?? []).filter((m) => !m.specs || m.specs.includes(research.spec)),
  ];
  const macros = [...(research.macros ?? []), ...common];
  const buffs = research.buffs ?? own.buffs;
  const buffsFrom = research.buffs ? research : shared;
  return {
    leveling: typeof character.leveling === "boolean" && character.leveling,
    tab: character.tab,
    primaryForTab: typeof character.primaryForTab === "boolean" && character.primaryForTab,
    scale: { class: character.classId, spec: character.specId, name: character.scaleName },
    usable: buildUsableGear(research),
    talentBuild: research.talents.map(({ level, talent, tree, rank }) => ({
      level,
      talent,
      tree,
      rank,
    })),
    sourcePriority: {
      ItemValue: { Score: ["Pawn"] },
      QuestSource: { QuestsOn: ["TauracleData"] },
      RouteSource: { StepsFor: ["RestedXP", "Aggregate"] },
    },
    citations: buildPlanCitations({ research, shared, macros, common, buffs, buffsFrom }),
    researchAsOf: research.asOf,
    ...(macros.length ? { macros: macros.map(macroOf(items)) } : {}),
    ...(buffs ? { buffs: buffs.map(formatBuff) } : {}),
    ...(research.comboPoints
      ? { comboPoints: { finisherAt: research.comboPoints.finisherAt } }
      : {}),
  };
}

const lua = (v, indent = "") => {
  if (Array.isArray(v)) return `{ ${v.map((x) => lua(x, indent)).join(", ")} }`;
  if (v && typeof v === "object") {
    const inner = `${indent}  `;
    const key = (k) =>
      /^\d+$/.test(k)
        ? `[${k}]`
        : /^[A-Za-z_]\w*$/.test(k) && !KEYWORDS.has(k)
          ? k
          : `[${JSON.stringify(k)}]`;
    const body = Object.entries(v).map(([k, x]) => `${inner}${key(k)} = ${lua(x, inner)},`);
    return `{\n${body.join("\n")}\n${indent}}`;
  }
  return typeof v === "string" ? JSON.stringify(v) : String(v);
};

export function compileBestArmor(data) {
  return Object.fromEntries(
    Object.entries(data.classes).map(([cls, c]) => [
      cls,
      Object.fromEntries(
        Object.entries(c.from).map(([type, level]) => {
          if (!(type in ARMOR_SUBCLASS)) throw new Error(`unknown armor type: ${cls} ${type}`);
          return [ARMOR_SUBCLASS[type], level];
        }),
      ),
    ]),
  );
}

const OVERRIDE_KINDS = ["objectives", "location", "itemSource", "start", "end"];

const pick = (o, keys) =>
  Object.fromEntries(
    keys.filter((k) => o?.[k] !== undefined && o[k] !== null).map((k) => [k, o[k]]),
  );
const spots = (list) =>
  (list ?? []).filter((p) => p.uiMapId != null).map((p) => pick(p, ["uiMapId", "x", "y"]));
const endpoint = (e) => ({
  ...pick(e, ["kind", "id", "name"]),
  ...(e.from?.length && { from: e.from.map((s) => pick(s, ["kind", "id", "name"])) }),
  points: spots(e.points),
});

const FIELDS = [
  [
    /^objectives$/,
    () => ["objectives", null, (v) => v.map((o) => pick(o, ["kind", "id", "name", "count"]))],
  ],
  [/^location:(\w+:\d+)$/, (m) => ["location", m[1], spots]],
  [
    /^itemSource:(\d+)$/,
    (m) => ["itemSource", m[1], (v) => v.map((s) => pick(s, ["kind", "id", "name"]))],
  ],
  [/^(start|end)$/, (m) => [m[1], null, endpoint]],
];

export function compileQuestOverrides(
  overrides,
  { reject = () => false, amend = (_field, value) => value } = {},
) {
  const quests = {};
  const counts = Object.fromEntries(OVERRIDE_KINDS.map((k) => [k, 0]));
  for (const [questId, fields] of Object.entries(overrides ?? {})) {
    for (const [field, override] of Object.entries(fields)) {
      if (override?.unresolved || override?.lowConfidence || reject(questId, field, override))
        continue;
      const row = FIELDS.map(([re, make]) => [re.exec(field), make]).find(([m]) => m);
      if (!row) throw new Error(`unknown override field: quest ${questId} ${field}`);
      const [kind, key, shape] = row[1](row[0]);
      quests[questId] ??= {};
      const quest = quests[questId];
      const value = shape(amend(field, override.value));
      if (key === null) quest[kind] = value;
      else {
        quest[kind] ??= {};
        quest[kind][key] = value;
      }
      counts[kind] += 1;
    }
  }
  return { quests, counts };
}

const CONTINENTS = new Set([1414, 1415]);
const shareRace = (a, b) =>
  typeof a !== "number" || typeof b !== "number" || (BigInt(a) & BigInt(b)) !== 0n;

function storeRows(store) {
  const read = new Map();
  return (name) => {
    if (!read.has(name)) {
      const file = join(store, `${name}.jsonl`);
      const text = existsSync(file) ? readFileSync(file, "utf8") : "";
      read.set(
        name,
        text
          .split("\n")
          .filter(Boolean)
          .map((l) => JSON.parse(l)),
      );
    }
    return read.get(name);
  };
}

export function itemSourceForOthers(store, rows = storeRows(store)) {
  const quest = new Map(rows("quest").map((r) => [r.id, r.fields ?? {}]));
  const related = new Map(
    rows("item")
      .filter((r) => r.fields?.extra?.relatedQuests?.length)
      .map((r) => [r.id, r.fields.extra.relatedQuests]),
  );
  const spawns = new Map(
    rows("npc").map((r) => [r.id, (r.fields?.spawns ?? []).map((s) => s.uiMapId)]),
  );
  const parent = new Map(
    rows("zone")
      .filter((r) => r.fields?.extra?.parentId !== undefined)
      .map((r) => [r.id, r.fields.extra.parentId]),
  );
  const continentOf = (uiMapId) => {
    let at = uiMapId;
    for (let depth = 0; at !== undefined && !CONTINENTS.has(at) && depth < 5; depth += 1)
      at = parent.get(at);
    return CONTINENTS.has(at) ? at : undefined;
  };
  const continents = (npcs) =>
    new Set(
      npcs
        .flatMap((n) => (n.kind === "npc" ? (spawns.get(n.id) ?? []) : []))
        .map(continentOf)
        .filter(Boolean),
    );
  return (questId, field, override) => {
    const item = /^itemSource:(\d+)$/.exec(field)?.[1];
    if (!item) return false;
    const questie = override.others?.questie ?? [];
    const named = override.value ?? [];
    if (
      questie.length <= named.length ||
      !named.every((v) => questie.some((q) => q.kind === v.kind && q.id === v.id))
    )
      return false;
    const own = quest.get(Number(questId));
    const quests = related.get(Number(item)) ?? [];
    if (
      !quests.length ||
      quests.includes(Number(questId)) ||
      quests.some((q) => shareRace(quest.get(q)?.races, own?.races))
    )
      return false;
    const home = continents([...(own?.starts ?? []), ...(own?.ends ?? [])]);
    const there = continents(named);
    return (
      home.size > 0 &&
      ![...there].some((c) => home.has(c)) &&
      [...continents(questie)].some((c) => home.has(c))
    );
  };
}

export function startOffHandedItem(store, rows = storeRows(store)) {
  const handed = new Set(
    rows("item")
      .map(handedStartItem)
      .filter((h) => h?.rewards.length)
      .map((h) => h.questId),
  );
  return (questId, field, override) =>
    field === "start" && override.value?.kind !== "item" && handed.has(Number(questId));
}

const BOSS = 3;

const RARES = new Set([2, 4]);
const RARE_DROP = 10;
const SURE_OBJECT = 50;

export function withoutRareSpawns(store, rows = storeRows(store)) {
  const rank = new Map(rows("npc").map((r) => [r.id, r.fields?.extra?.classification]));
  const sources = new Map(rows("item").map((r) => [r.id, r.fields?.sources ?? []]));
  return (field, value) => {
    const item = Number(/^itemSource:(\d+)$/.exec(field)?.[1]);
    const named = item && Array.isArray(value) ? value : [];
    const chance = (kind, id) =>
      sources.get(item)?.find((s) => s.kind === kind && s.id === id)?.chance;
    const mobs = named.filter((v) => v.kind === "npc");
    const rare =
      mobs.length > 0 &&
      mobs.every((m) => RARES.has(rank.get(m.id)) && chance("drop", m.id) < RARE_DROP) &&
      named.some((v) => v.kind === "object" && chance("object", v.id) >= SURE_OBJECT);
    return rare ? named.filter((v) => v.kind !== "npc") : value;
  };
}

const anyOf =
  (...rules) =>
  (...args) =>
    rules.some((rule) => rule(...args));

export function itemPlacesOnFriendly(store, rows = storeRows(store)) {
  const key = (uiMapId, x, y) => `${uiMapId}:${Math.round(x * 10)}:${Math.round(y * 10)}`;
  const friendlyAt = new Map();
  for (const r of rows("npc")) {
    const react = r.fields?.extra?.react;
    if (
      !(Array.isArray(react) && react[0] === 1 && react[1] === 1) ||
      r.fields?.extra?.classification === BOSS
    )
      continue;
    const loot = new Set((r.fields?.loot ?? []).map((l) => l.itemId));
    for (const p of r.fields?.spawns ?? []) {
      const k = key(p.uiMapId, p.x, p.y);
      friendlyAt.set(k, [...(friendlyAt.get(k) ?? []), { id: r.id, loot }]);
    }
  }
  const droppers = new Map(
    rows("item").map((r) => [
      r.id,
      new Set((r.fields?.sources ?? []).filter((x) => x.kind === "drop").map((x) => x.id)),
    ]),
  );
  return (_questId, field, override) => {
    const item = /^location:item:(\d+)$/.exec(field)?.[1];
    const points = item && Array.isArray(override.value) ? override.value : [];
    const drops = droppers.get(Number(item));
    return (
      points.length > 0 &&
      points.every((p) =>
        (friendlyAt.get(key(p.uiMapId, p.x * 100, p.y * 100)) ?? []).some(
          ({ id, loot }) => drops?.has(id) || loot.has(Number(item)),
        ),
      )
    );
  };
}

export function renderPlanLua(plans, { refreshedAt, barRoles, bestArmor, quests } = {}) {
  const byClass = {};
  const defaults = {};
  const specs = {};
  for (const p of plans) {
    const { class: classId, spec } = p.scale;
    byClass[classId] ??= {};
    byClass[classId][spec] = p;
    specs[classId] ??= {};
    specs[classId][spec] = { name: p.scale.name, tab: p.tab, primaryForTab: p.primaryForTab };
    if (p.leveling) {
      if (defaults[classId] !== undefined)
        throw new Error(`two leveling specs for class ${classId}`);
      defaults[classId] = spec;
    }
  }
  const roles = barRoles && {
    zones: barRoles.zones,
    items: barRoles.items,
    ...(barRoles.sideItems
      ? { sideItems: { bars: barRoles.sideItems.bars, groups: barRoles.sideItems.groups } }
      : {}),
    shared: barRoles.shared,
    classes: barRoles.classes,
    ...(barRoles.modes
      ? {
          modes: {
            list: barRoles.modes.list.map(({ key, select, when, label }) => ({
              key,
              select,
              ...(when ? { when } : {}),
              label,
            })),
            ...(barRoles.modes.contexts
              ? { contexts: (({ basis, ...rest }) => rest)(barRoles.modes.contexts) }
              : {}),
          },
        }
      : {}),
  };
  const generated = {
    plans: byClass,
    defaults,
    specs,
    ...(roles ? { barRoles: roles } : {}),
    ...(bestArmor ? { bestArmor: compileBestArmor(bestArmor) } : {}),
    ...(refreshedAt ? { refreshedAt } : {}),
  };
  return [
    "-- Generated by tools/plan.mjs. Do not edit; rerun the tool.",
    "local _, ns = ...",
    `ns.GeneratedPlan = ${lua(generated)}`,
    ...(quests ? [`ns.GeneratedQuests = ${lua(quests)}`] : []),
    "",
  ].join("\n");
}

const readJson = (path) => JSON.parse(readFileSync(path, "utf8"));

export function pickResearch(
  spec,
  { repo = repoRoot, liveDir = join(repoRoot, "data", "live", "research") } = {},
) {
  const trackedPath = join(repo, spec.research);
  const tracked = readJson(trackedPath);
  const livePath = join(liveDir, basename(spec.research));
  if (existsSync(livePath)) {
    const live = readJson(livePath);
    if (Date.parse(live.asOf) >= Date.parse(tracked.asOf))
      return { research: live, path: livePath, from: "live" };
  }
  return { research: tracked, path: trackedPath, from: "tracked" };
}

const PLAN_ROWS = `
__plan = { refreshedAt = ns.GeneratedPlan and ns.GeneratedPlan.refreshedAt, rows = {} }
for c, byClass in pairs(ns.GeneratedPlan and ns.GeneratedPlan.plans or {}) do
  for s, p in pairs(byClass) do __plan.rows[#__plan.rows + 1] = { key = c .. ":" .. s, asOf = p.researchAsOf } end
end`;

export async function readPlanFile(path) {
  if (!existsSync(path)) return null;
  const source = readFileSync(path, "utf8").replace(/^local _, ns = \.\.\.$/m, "ns = {}");
  const { __plan } = await readGlobals(`${source}\n${PLAN_ROWS}`, ["__plan"]);
  return {
    refreshedAt: __plan.refreshedAt,
    researchAsOf: Object.fromEntries((__plan.rows ?? []).map((r) => [r.key, r.asOf])),
  };
}

function olderThanDisk(disk, plans) {
  const out = [];
  for (const p of plans) {
    const was = disk?.researchAsOf[`${p.scale.class}:${p.scale.spec}`];
    if (was && Date.parse(p.researchAsOf) < Date.parse(was))
      out.push(`class=${p.scale.class} spec=${p.scale.spec} disk=${was} new=${p.researchAsOf}`);
  }
  return out;
}

export async function writePlan({
  specsPath = join(repoRoot, "data", "specs.json"),
  repo = repoRoot,
  liveDir,
  now = () => new Date(),
  dest = join(addonRoot, "Tauracle", "Generated", "Plan.lua"),
  overridesPath = join(repo, "data", "overrides", "quests.json"),
  store = join(repo, "data", "forever", "store"),
} = {}) {
  const shared = readJsonIf(join(repo, "data", "research", "shared-macros.json"));
  const barRoles = readJsonIf(join(repo, "data", "research", "bar-roles.json"));
  const plans = readJson(specsPath).specs.map((s) => {
    const picked = pickResearch(s, { repo, liveDir });
    return { ...buildPlan(s, picked.research, shared, barRoles?.items), from: picked.from };
  });
  const rows = storeRows(store);
  const { quests, counts } = compileQuestOverrides(readJsonIf(overridesPath, {}), {
    reject: anyOf(
      itemSourceForOthers(store, rows),
      itemPlacesOnFriendly(store, rows),
      startOffHandedItem(store, rows),
    ),
    amend: withoutRareSpawns(store, rows),
  });
  const questSummary = { count: Object.keys(quests).length, counts };
  const refused = olderThanDisk(await readPlanFile(dest), plans);
  if (refused.length) return { plans, refused, quests: questSummary };
  mkdirSync(join(dest, ".."), { recursive: true });
  const bestArmor = readJsonIf(join(repo, "data", "research", "best-armor.json"));
  writeFileSync(
    `${dest}.tmp`,
    renderPlanLua(
      plans.map(({ from, ...p }) => p),
      { refreshedAt: now().toISOString(), barRoles, bestArmor, quests },
    ),
  );
  renameSync(`${dest}.tmp`, dest);
  return { plans, refused, quests: questSummary };
}

if (import.meta.main) {
  const { values: cli } = parseArgs({ options: { overrides: { type: "string" } } });
  const { plans, refused, quests } = await writePlan(
    cli.overrides ? { overridesPath: cli.overrides } : {},
  );
  if (refused.length) {
    for (const line of refused)
      console.error(`refused: research older than the plan on disk: ${line}`);
    process.exit(1);
  }
  for (const p of plans) {
    printLine(
      `class=${p.scale.class} spec=${p.scale.spec} scale=${p.scale.name}${p.leveling ? " leveling" : ""} talents=${p.talentBuild.length} research=${p.researchAsOf} from=${p.from}`,
    );
  }
  printLine(
    `quest-overrides quests=${quests.count} ${OVERRIDE_KINDS.map((k) => `${k}=${quests.counts[k]}`).join(" ")}`,
  );
}
