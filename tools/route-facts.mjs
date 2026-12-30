import { createReadStream, existsSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";

import { handedStartItem } from "./data/quests.mjs";
import { readJsonl } from "./forever/lib/jsonl.mjs";
import { byCodeUnit } from "./order.mjs";

export const CONTINENT_MAPS = new Set([1414, 1415]);
export const SIDELINE_SORTS = new Set([-22, -284, -641, -666]);

const OWN_CLIENT = new Set(["client-cache", "saves"]);
const SIDELINE_GROUPS = new Set([5, 7]);
const QUEST_ITEM_CLASS = 12;
const SOURCEMORE_QUEST = 5;
const ELITE_QUEST = 1;
const DUNGEON_QUEST = 81;
const MOUNT_OBJECTIVE =
  /\blearn the \w+ riding skill\b|\bchoose your (first|epic) mount\b|\blearn to summon your \w+/i;

export const emptyFacts = () => ({
  quests: new Map(),
  battlegrounds: new Set(),
  continents: new Map(),
  factions: new Map(),
  reputation: {},
  droppers: new Map(),
  spawnZones: new Map(),
  rewards: new Map(),
});

function applyQuestSourceFlags(fact, sources, extra) {
  const listed = Object.values(sources).some((s) => s.startsWith("wowhead"));
  const classicOnly = extra?.source === "classic" && extra?.hidden === "always" && !listed;
  if (classicOnly || !Object.values(sources).some((s) => s !== "questie" && s !== "db2"))
    fact.absent = true;
  if (
    Object.entries(sources).some(
      ([field, s]) =>
        OWN_CLIENT.has(s) || (s === "eglink" && (field === "starts" || field === "ends")),
    )
  )
    fact.seen = true;
}

function buildQuestFact(r) {
  const fact = {};
  const extra = r.fields?.extra;
  if (typeof r.fields?.faction === "string") fact.faction = r.fields.faction;
  if (extra?.category2 === 9) fact.seasonal = true;
  if (typeof extra?.xp === "number") fact.xp = extra.xp;
  if (SIDELINE_GROUPS.has(extra?.category2) || SIDELINE_SORTS.has(extra?.category))
    fact.sideline = true;
  applyQuestSourceFlags(fact, r.sources ?? {}, extra);
  const asked = r.fields?.objectives ?? [];
  if (asked.some((o) => MOUNT_OBJECTIVE.test(o.text ?? ""))) fact.mount = true;
  const targets = (extra?.wants ?? []).filter((w) => w.kind === "npc").map((w) => w.id);
  if (extra?.type === DUNGEON_QUEST && targets.length) fact.dungeonTargets = targets;
  if (extra?.type === ELITE_QUEST && extra.questTag === ELITE_QUEST) fact.elite = true;
  fact.name = r.fields?.name;
  fact.ask = asked.find((o) => o.kind === "text")?.text;
  fact.needs = asked.filter((o) => o.kind === "requirement").map((o) => o.text);
  fact.asks = asked
    .filter((o) => o.kind === "requirement")
    .map((o) => ({ text: o.text, count: o.count ?? 1 }));
  return fact;
}

async function readQuestFacts(records, facts) {
  const rewardsOf = new Map();
  for await (const r of records("quest")) {
    const rewards = (r.fields?.extra?.itemrewards ?? []).map(([id]) => id);
    if (rewards.length) rewardsOf.set(r.id, rewards);
    facts.quests.set(r.id, buildQuestFact(r));
  }
  return rewardsOf;
}

function recordSpellFact(r, taught, toolNames) {
  const extra = r.fields?.extra ?? {};
  for (const list of Object.values(extra.questTaught ?? {}))
    for (const e of list)
      for (const id of e.quests ?? []) taught.set(id, [...(taught.get(id) ?? []), `spell:${r.id}`]);
  const lines = extra.lines ?? [];
  const at = lines.indexOf("Tools:");
  if (extra.trainerClasses?.length && at >= 0 && typeof lines[at + 1] === "string") {
    for (const name of lines[at + 1].split(", ")) toolNames.add(name);
  }
}

async function readSpellFacts(records) {
  const taught = new Map();
  const toolNames = new Set();
  for await (const r of records("spell")) recordSpellFact(r, taught, toolNames);
  return { taught, toolNames };
}

function recordItemUses(r, facts) {
  if (
    r.fields?.class !== QUEST_ITEM_CLASS ||
    !(r.fields.extra?.effects ?? []).some((e) => e.startsWith("Use:"))
  )
    return;
  for (const s of r.fields.extra.sourcemore ?? []) {
    const fact = s.t === SOURCEMORE_QUEST ? facts.quests.get(s.ti) : undefined;
    if (fact) fact.uses = [...(fact.uses ?? []), r.fields.name];
  }
}

async function readItemFacts(records, toolNames, facts) {
  const tools = new Set();
  const handing = new Set();
  for await (const r of records("item")) {
    if (toolNames.has(r.fields?.name)) tools.add(r.id);
    for (const id of handedStartItem(r)?.rewards ?? []) handing.add(id);
    const sources = r.fields?.sources ?? [];
    const drops = [
      ...(r.fields?.extra?.npcDrops ?? []),
      ...sources.filter((s) => s.kind === "drop").map((s) => s.id),
    ];
    if (drops.length) facts.droppers.set(r.id, new Set(drops));
    if (sources.length && sources.every((s) => s.kind === "quest"))
      facts.rewards.set(r.id, { questId: sources[0].id });
    recordItemUses(r, facts);
  }
  return { tools, handing };
}

async function readNpcSpawnZones(npcPath, facts) {
  const dropping = new Set([...facts.droppers.values()].flatMap((ids) => [...ids]));
  if (!dropping.size || !existsSync(npcPath)) return;
  for await (const line of createInterface({
    input: createReadStream(npcPath),
    crlfDelay: Number.POSITIVE_INFINITY,
  })) {
    const id = Number(/^\{"id":(\d+)/.exec(line)?.[1]);
    if (!dropping.has(id)) continue;
    facts.spawnZones.set(
      id,
      new Set((JSON.parse(line).fields?.spawns ?? []).map((p) => p.uiMapId)),
    );
  }
}

async function readZoneContinents(records, facts) {
  const maps = new Map();
  for await (const r of records("zone")) {
    const extra = r.fields?.extra ?? {};
    if (extra.zoneType === "Battleground") facts.battlegrounds.add(r.id);
    if (/\/maps\/\d+/.test(extra.url ?? "")) maps.set(r.id, extra);
  }
  for (const [id, extra] of maps) {
    if (extra.type !== 3) continue;
    let parent = extra.parentId;
    for (
      let depth = 0;
      parent !== undefined && !CONTINENT_MAPS.has(parent) && depth < 4;
      depth += 1
    )
      parent = maps.get(parent)?.parentId;
    if (CONTINENT_MAPS.has(parent)) facts.continents.set(id, parent);
  }
}

export async function readForeverFacts(storeDir) {
  const facts = emptyFacts();
  const file = (name) => join(storeDir, `${name}.jsonl`);
  const records = (name) => (existsSync(file(name)) ? readJsonl(file(name)) : []);
  const rewardsOf = await readQuestFacts(records, facts);
  const { taught, toolNames } = await readSpellFacts(records);
  const { tools, handing } = await readItemFacts(records, toolNames, facts);
  for (const [id, fact] of facts.quests) {
    const teaches = [
      ...new Set([
        ...(taught.get(id) ?? []),
        ...(rewardsOf.get(id) ?? [])
          .filter((item) => tools.has(item))
          .map((item) => `item:${item}`),
      ]),
    ].sort(byCodeUnit);
    if (teaches.length) Object.assign(fact, { ability: true, teaches });
    if (handing.has(id)) fact.handsStartItem = true;
  }
  for (const [item, r] of facts.rewards) {
    const fact = facts.quests.get(r.questId);
    if (fact?.name) facts.rewards.set(item, { ...r, name: fact.name, asks: fact.asks });
    else facts.rewards.delete(item);
  }
  await readNpcSpawnZones(file("npc"), facts);
  await readZoneContinents(records, facts);
  for await (const r of records("faction"))
    if (typeof r.fields?.name === "string") facts.factions.set(r.id, r.fields.name);
  return facts;
}
