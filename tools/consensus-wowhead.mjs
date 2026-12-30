import { createHash } from "node:crypto";

import { textKey } from "./forever/values.mjs";

const MIN_SOURCE_SHARE = 0.01;
const LINK_KINDS = {
  item: "item",
  npc: "npc",
  object: "object",
  faction: "reputation",
  spell: "spell",
};
const MAPPER_KINDS = { 1: "npc", 2: "object" };
const SOURCE_VIEWS = { "contained-in-object": "object", "dropped-by": "npc" };
const ENTITIES = {
  "&nbsp;": " ",
  "&amp;": "&",
  "&quot;": '"',
  "&#39;": "'",
  "&#039;": "'",
  "&lt;": "<",
  "&gt;": ">",
};

export class ParseError extends Error {}

export class NotFoundError extends Error {}

export const round = (n) => Number(n.toFixed(4));
export const pct = ([x, y], uiMapId) => ({ uiMapId, x: round(x / 100), y: round(y / 100) });

export const byKindId = (a, b) =>
  a.kind < b.kind
    ? -1
    : a.kind > b.kind
      ? 1
      : (a.id ?? 0) - (b.id ?? 0) || textKey(a.name).localeCompare(textKey(b.name));

const decode = (s) => s.replace(/&(?:nbsp|amp|quot|#0?39|lt|gt);/g, (m) => ENTITIES[m]);

const stripTags = (html) => {
  let text = html.replace(/<br\s*\/?>/gi, "\n");
  let prev;
  do {
    prev = text;
    text = text.replace(/<[^>]+>/g, "");
  } while (text !== prev);
  return text;
};

const plain = (html) =>
  decode(stripTags(html))
    .replace(/[ \t]+/g, " ")
    .replace(/ *\n */g, "\n")
    .trim();

const hash = (s) => createHash("sha256").update(s).digest("hex").slice(0, 16);

function skipJsonString(text, start) {
  for (let i = start + 1; i < text.length; i += 1) {
    if (text[i] === "\\") i += 1;
    else if (text[i] === '"') return i;
  }
  return text.length;
}

function jsonAt(text, start) {
  let depth = 0;
  for (let i = start; i < text.length; i += 1) {
    const c = text[i];
    if (c === '"') i = skipJsonString(text, i);
    else if (c === "[" || c === "{") depth += 1;
    else if (c === "]" || c === "}") {
      depth -= 1;
      if (depth === 0) return JSON.parse(text.slice(start, i + 1));
    }
  }
  throw new ParseError(`unterminated JSON at ${start}`);
}

export function areaMap(lua) {
  const map = new Map();
  for (const m of lua.matchAll(/^\s*\[(\d+)\]\s*=\s*(\d+)\s*,/gm))
    if (Number(m[2])) map.set(Number(m[1]), Number(m[2]));
  return map;
}

export function parseTooltip(json) {
  let data;
  try {
    data = JSON.parse(/^```(?:json)?\n([\s\S]*)\n```$/.exec(json.trim())?.[1] ?? json);
  } catch {
    throw new ParseError("Wowhead tooltip is not JSON");
  }
  if (data?.error === "Entity not found") throw new NotFoundError("tooltip: Entity not found");
  if (typeof data?.name !== "string" || typeof data.tooltip !== "string")
    throw new ParseError("Wowhead tooltip has no name and tooltip");
  const body = plain(data.tooltip.replace(/^<table>.*?<\/table>/, ""));
  const [text, reqs = ""] = body.split(/\n?Requirements:\n?/);
  const requirements = reqs
    .split("\n")
    .map((l) => /^-\s*(.+?)(?:\s+x\s+(\d+))?$/.exec(l.trim()))
    .filter(Boolean)
    .map((m) => ({ name: m[1], count: m[2] ? Number(m[2]) : null }));
  return {
    name: data.name,
    text: text.trim(),
    requirements,
    hash: hash(JSON.stringify([data.name, text.trim(), requirements])),
  };
}

function topRows(html, start) {
  const rows = [];
  const tag = /<(\/?)(table|tr)\b[^>]*>/g;
  tag.lastIndex = start;
  let depth = 0;
  let open = -1;
  for (let m = tag.exec(html); m; m = tag.exec(html)) {
    const [, close, name] = m;
    if (name === "table") depth += close ? -1 : 1;
    else if (depth === 1 && !close) open = m.index;
    else if (depth === 1 && close && open >= 0) {
      rows.push(html.slice(open, m.index));
      open = -1;
    }
    if (depth === 0) break;
  }
  return rows;
}

function objectiveRow(row) {
  const td = row.slice(row.indexOf("<td"));
  if (/\(Provided\)|>Provided</.test(td) || /class="money/.test(td)) return null;
  const qty = /data-icon-list-quantity="(\d+)"/.exec(row);
  const count = qty ? Number(qty[1]) : null;
  if (/id="npcgroup-\d+"/.test(td)) {
    const heading =
      /<a class="disclosure[^"]*"[^>]*>([\s\S]*?)<\/a>\s*(?:&nbsp;|\s)*\((\d+)\)/.exec(td);
    const group = [...new Set([...td.matchAll(/\/npc=(\d+)/g)].map((m) => Number(m[1])))];
    return {
      kind: "npc",
      id: null,
      name: heading ? plain(heading[1]) : "",
      count: heading ? Number(heading[2]) : count,
      group,
    };
  }
  const link = /<a href="[^"]*\/(item|npc|object|faction|spell)=(\d+)[^"]*"[^>]*>([^<]+)<\/a>/.exec(
    td,
  );
  if (link)
    return { kind: LINK_KINDS[link[1]], id: Number(link[2]), name: decode(link[3]).trim(), count };
  const name = plain(
    td.replace(/<span class="icon-list-quantity-wrapper"[\s\S]*?<\/span>\s*\)?\s*<\/span>/, ""),
  )
    .replace(/\s*\(\d+\)\s*$/, "")
    .trim();
  const icon = /<a href="[^"]*\/(item|npc|object|faction|spell)=(\d+)[^"]*"/.exec(row);
  if (icon) return { kind: LINK_KINDS[icon[1]], id: Number(icon[2]), name, count };
  return name ? { kind: "event", id: null, name, count } : null;
}

const addedEnds = (info) =>
  new Set(
    (info.envChange?.lines ?? [])
      .map((l) => /^Quest givers: adds Ends at (.+)$/.exec(l)?.[1])
      .filter(Boolean),
  );

function parsePageObjectives(html, h1) {
  const description = html.indexOf(">Description<", h1);
  const table = html.indexOf('<table class="icon-list">', h1);
  const objectives = [];
  if (table < 0 || (description >= 0 && table >= description)) return objectives;
  const grouped = new Set();
  for (const row of topRows(html, table)) {
    const o = objectiveRow(row);
    if (!o || (o.kind === "npc" && grouped.has(o.id))) continue;
    for (const id of o.group ?? []) grouped.add(id);
    objectives.push(o);
  }
  return objectives;
}

function addMapperPoint(p, uiMapId, listed, sources) {
  const rawCoords = p.coords ?? (p.coord ? [p.coord] : []);
  const points = uiMapId ? rawCoords.map((c) => pct(c, uiMapId)) : [];
  const kind = MAPPER_KINDS[p.type] ?? "npc";
  if (p.point === "start" || p.point === "end") {
    const list = listed[p.point];
    const prior = list.find((e) => e.id === p.id);
    if (prior) prior.points.push(...points);
    else list.push({ kind, id: p.id, name: p.name, points });
  } else if (p.item || p.point === "requirement" || p.point === "sourcerequirement") {
    sources.push({ kind, id: p.id, name: p.name, item: p.item ?? null, points });
  }
}

function parseQuestMapper(html, areas) {
  const listed = { start: [], end: [] };
  const sources = [];
  const mapper = /new Mapper\(/.exec(html);
  if (!mapper) return { listed, sources };
  const data = jsonAt(html, mapper.index + mapper[0].length);
  for (const [area, zone] of Object.entries(data.objectives ?? {})) {
    const uiMapId = areas.get(Number(area));
    for (const p of (zone.levels ?? []).flat()) addMapperPoint(p, uiMapId, listed, sources);
  }
  return { listed, sources };
}

function resolveQuestEnds(html, info, listed) {
  const added = listed.end.find((e) => addedEnds(info).has(e.name));
  const ends = { start: listed.start[0] ?? null, end: added ?? listed.end[0] ?? null };
  for (const [which, icon] of [
    ["start", "quest-start"],
    ["end", "quest-end"],
  ]) {
    if (ends[which]) continue;
    const m = new RegExp(
      `\\[icon name=${icon}\\][^\\[]*\\[url=\\\\?/forever\\\\?/(npc|object|item)=(\\d+)[^\\]]*\\]([^\\[]+)\\[`,
    ).exec(html);
    if (m) ends[which] = { kind: LINK_KINDS[m[1]], id: Number(m[2]), name: m[3], points: [] };
  }
  return { ends, added };
}

export function parseQuestPage(html, areas) {
  const g = /\$\.extend\(g_quests\[(\d+)\],\s*/.exec(html);
  if (!g) throw new ParseError("not a Wowhead quest page: no g_quests entry");
  const info = jsonAt(html, g.index + g[0].length);
  const objectives = parsePageObjectives(html, html.indexOf("<h1"));
  const { listed, sources } = parseQuestMapper(html, areas);
  const { ends, added } = resolveQuestEnds(html, info, listed);
  return {
    id: Number(g[1]),
    name: info.name,
    objectives,
    start: ends.start,
    end: ends.end,
    sources,
    ...(added && ends.end === added && { endAdded: true }),
  };
}

export function parseMapperData(html) {
  const m = /g_mapperData\s*=\s*/.exec(html);
  if (!m && /\$\.extend\(g_(?:npcs|objects)\[\d+\]/.test(html)) return [];
  if (!m) throw new ParseError("page has no g_mapperData");
  const data = jsonAt(html, m.index + m[0].length);
  return Object.values(data)
    .flat()
    .flatMap((z) =>
      (z.coords ?? []).filter(([x, y]) => x !== 0 || y !== 0).map((c) => pct(c, z.uiMapId)),
    );
}

export function parseListviews(html) {
  const views = {};
  const starts = [...html.matchAll(/new Listview\(\{/g)].map((m) => m.index);
  starts.forEach((s, i) => {
    const call = html.slice(s, starts[i + 1] ?? html.length);
    const id = /\bid:\s*'([^']+)'/.exec(call);
    const data = /\bdata:\s*\[/.exec(call);
    if (id && data) views[id[1]] = jsonAt(call, data.index + data[0].length - 1);
  });
  return views;
}

export function itemSources(html) {
  const views = parseListviews(html);
  return Object.entries(SOURCE_VIEWS)
    .flatMap(([view, kind]) =>
      (views[view] ?? [])
        .filter((r) => r.count > 0 && r.outof > 0 && r.count / r.outof >= MIN_SOURCE_SHARE)
        .map((r) => ({ kind, id: r.id, name: r.name })),
    )
    .sort(byKindId);
}
