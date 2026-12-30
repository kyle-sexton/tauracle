import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { inflateRawSync } from "node:zlib";

import { decodeCbor, luaList, spotOf } from "./lib.mjs";

export const SOURCE = "saves";

const ALPHABET = new Map(
  [..."abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789()"].map((c, i) => [c, i]),
);

export function decodePrint(text) {
  const out = [];
  let acc = 0;
  let bits = 0;
  for (const c of text.trim()) {
    acc |= ALPHABET.get(c) << bits;
    bits += 6;
    while (bits >= 8) {
      out.push(acc & 255);
      acc >>>= 8;
      bits -= 8;
    }
  }
  return Buffer.from(out);
}

export const sessionsOf = (lua) =>
  [...lua.matchAll(/\["encoded"\] = "([^"]+)"/g)].map((m) =>
    decodeCbor(inflateRawSync(decodePrint(m[1]))),
  );

function valueAt(stream, t) {
  let found;
  for (const e of luaList(stream)) {
    if (e.t > t + 1e-6) break;
    found = e.v;
  }
  return found;
}

const unitOf = (guid) => {
  const m = /^(Creature|GameObject)-\d+-\d+-\d+-\d+-(\d+)-/.exec(guid ?? "");
  return m ? { kind: m[1] === "Creature" ? "npc" : "object", id: Number(m[2]) } : null;
};

const WINDOWS = new Set([
  "QUEST_DETAIL",
  "QUEST_PROGRESS",
  "QUEST_COMPLETE",
  "GOSSIP_SHOW",
  "MERCHANT_SHOW",
  "TRAINER_SHOW",
  "TAXIMAP_OPENED",
]);
const ENDS = { QUEST_DETAIL: "starts", QUEST_PROGRESS: "ends", QUEST_COMPLETE: "ends" };

function collectWindowEvent(e, f, who, seen) {
  if (e.e === "QUEST_TURNED_IN") {
    const [quest, xp] = luaList(e.a);
    if (quest > 0 && xp > 0) seen.xp.push({ quest, xp });
  }
  if (!WINDOWS.has(e.e)) return;
  const unit = unitOf(valueAt(who.npc, e.t));
  if (!unit) return;
  const map = valueAt(f["C_Map.GetBestMapForUnit"]?.player, e.t);
  const p = valueAt(f["C_Map.GetPlayerMapPosition"]?.player, e.t);
  const quest = ENDS[e.e] && valueAt(f.GetQuestID, e.t);
  seen.windows.push({
    who: unit,
    ...(quest > 0 ? { quest, field: ENDS[e.e] } : {}),
    ...(map > 0 && p ? { at: spotOf(map, p.x, p.y) } : {}),
  });
}

function collectUnitLevels(f, who, seen) {
  for (const [unit, stream] of Object.entries(f.UnitLevel ?? {})) {
    if (!/^(target|npc|mouseover|questnpc|nameplate\d+)$/.test(unit)) continue;
    for (const e of luaList(stream)) {
      const found = e.v > 0 && unitOf(valueAt(who[unit], e.t));
      if (found?.kind === "npc") seen.levels.push({ who: found, level: e.v });
    }
  }
}

export function sightings(session) {
  const f = session.functions ?? {};
  const who = f.UnitGUID ?? {};
  const seen = { windows: [], levels: [], xp: [] };
  for (const e of luaList(session.events)) collectWindowEvent(e, f, who, seen);
  collectUnitLevels(f, who, seen);
  return seen;
}

const CONTRIBUTED_KINDS = { creature: "npc", gameobject: "object", item: "item" };

export const contributed = (lua) =>
  [...lua.matchAll(/\["envelope"\] = "((?:[^"\\]|\\.)*)"/g)].flatMap(([, text]) => {
    const line = (name) => new RegExp(`(?:^|\\\\n)${name}=([^\\\\]*)`).exec(text)?.[1];
    const quest = Number(line("quest"));
    const id = Number.parseInt(line("npc"), 10);
    const kind = CONTRIBUTED_KINDS[line("kind")];
    const event = line("event");
    if (!(quest > 0 && id > 0 && kind) || !["accept", "progress", "complete"].includes(event))
      return [];
    return [{ quest, field: event === "accept" ? "starts" : "ends", who: { kind, id } }];
  });

function addUnique(o, key, value) {
  o[key] ??= [];
  const values = o[key];
  if (!values.some((v) => JSON.stringify(v) === JSON.stringify(value))) values.push(value);
}

function mergeSighting(s, seen) {
  for (const w of s.windows ?? []) {
    if (w.quest) addUnique(seen("quest", w.quest), w.field, w.who);
    if (w.at) addUnique(seen(w.who.kind, w.who.id), "at", w.at);
  }
  for (const l of s.levels ?? []) addUnique(seen("npc", l.who.id), "levels", l.level);
  for (const x of s.xp ?? []) addUnique(seen("quest", x.quest), "xp", x.xp);
}

export function seenRecords(list) {
  const out = { quest: new Map(), npc: new Map(), object: new Map() };
  const seen = (type, id) => out[type].get(id) ?? out[type].set(id, {}).get(id);
  for (const s of list) mergeSighting(s, seen);
  return Object.fromEntries(
    Object.entries(out).map(([type, map]) => [
      type,
      [...map].sort(([a], [b]) => a - b).map(([id, v]) => ({ id, fields: { extra: { seen: v } } })),
    ]),
  );
}

export async function extract(addonsDir) {
  const root = join(addonsDir, "..", "..", "WTF", "Account");
  if (!existsSync(root)) return { build: null, byType: {} };
  const files = readdirSync(root, { recursive: true })
    .map(String)
    .filter((f) => /SavedVariables[\\/](QuestieTrace|SpokenContributions)\.lua$/.test(f))
    .sort();
  let build = null;
  const list = [];
  for (const file of files) {
    const lua = readFileSync(join(root, file), "utf8");
    if (file.endsWith("SpokenContributions.lua")) list.push({ windows: contributed(lua) });
    else {
      for (const session of sessionsOf(lua)) {
        const client = Number(luaList(session.buildInfo)[1]);
        if (client > Number(build ?? 0)) build = String(client);
        list.push(sightings(session));
      }
    }
  }
  return { build, byType: seenRecords(list) };
}
