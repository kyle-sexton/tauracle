/**
 * Quest-data consensus (D37, D38): for the route's quests (both factions) and the quests the game recorded
 * (data/observed/quests.json), reads each source per field, picks the winner by data/authority.json (tools/forever/vet.mjs,
 * the quest fields objectives, location, itemSource, start and end), logs every disagreement,
 * and writes data/overrides/quests.json with only the fields whose winner differs from QuestieDB, each citing its
 * source (a `page` such as 'quest=30', a `url` or a `file`), plus each field no rule settles as { unresolved: true, candidates } (tools/plan.mjs skips it). No LLM and no
 * guessing: every value comes from a parser below. Usage:
 *   node tools/consensus.mjs [--quest <id>] [--dry-run] [--max-pages <n>] [--budget daily|research]
 *                            [--config <tauracle.config.json>] [--data <data/quests>] [--observed <file>] [--questie <QuestieDB folder>]
 *                            [--cache-only] [--out <folder for quests.json and checked.json, default data/overrides>]
 *                            [--all] [--tooltip-max-age <days>] [--tooltip-fresh <file: JSON array of quest ids>]
 *                            [--foreverdb <the ForeverDB collector's out/foreverdb folder>] [--players <out/eglink folder>]
 *                            [--web-cache <page cache folder, default data/web-cache; raw pages under its .raw>]
 * Quest tooltips are read again after --tooltip-max-age days (default 1); the ids --tooltip-fresh names are read again
 * now. tools/forever.mjs --daily passes 7 and the quests its tooltip step fetched on a day the build gate held.
 * --all checks every QuestieDB quest in data/quests as well as the route and the game record, merges into the existing
 * overrides. Every run prints `progress done=<n>/<total> pages=<p> credits=<c>` every PROGRESS_EVERY quests and writes
 * quests.json and checked.json at each of those lines, so a killed run resumes from what it wrote and the page cache.
 * Wowhead pages (Firecrawl raw HTML through tools/web.mjs, one credit each) are read only when a quest is new to the
 * raw cache or its tooltip hash changed (data/overrides/checked.json); otherwise the cached page is used. A page whose fetch failed is recorded in checked.json (`failed`: page -> { at, reason, code,
 * tooltipHash, questieVersion }); tools/web.mjs failureClass sorts it: a transient failure (5xx, 429, network,
 * challenge page) is tried again on the next run, a permanent one only after RETRY_DAYS or when the quest's inputs
 * change. --all takes the shared run lock (tools/forever/lib/runlock.mjs); a blocked run logs that and exits 0. A quest with
 * a page it could not read keeps its existing override unchanged. ForeverDB quests come from the collector's output
 * (tools/forever/foreverdb.mjs questAnswers, --foreverdb <its out/foreverdb folder>, default data/forever/out/foreverdb):
 * consensus makes no ForeverDB request, so it never spends the account's daily calls; the list rows the collector reads
 * carry starts, ends and chain, so no quest detail call is needed. A start or end that is an item (the item starts or
 * ends the quest) is placed where the item comes from: the spots of its Wowhead item page's first MAX_SOURCE_PAGES
 * sources, keeping kind item, its id and name; an item page left unread leaves it without spots.
 * QuestieDB objective `count` in data/quests is not a count (the dump writes QuestieDB's icon type there), so it is
 * never read; counts come from the game or Wowhead only.
 */
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from './config.mjs';
import { compileInstalled, readQuestData, routeQuestIds } from './route.mjs';
import { failureClass, fetchPage, liveOptions, rawBody, slug } from './web.mjs';
import { objectivePlaces } from './forever/eglink.mjs';
import { loadEvidence } from './forever/evidence.mjs';
import { installedRedrawn, share, withoutEraCopies } from './forever/frames.mjs';
import { questAnswers } from './forever/foreverdb.mjs';
import { withRunLock } from './forever/lib/runlock.mjs';
import { sameValue, textKey } from './forever/values.mjs';
import { decide as vet, loadAuthority, ruleFor } from './forever/vet.mjs';
import { loadUiMapTypes, WIDE_ONLY, zonePositions } from './forever/maps.mjs';
import { foreverRoot } from './forever/build.mjs';

/** Consensus source name -> its name in data/authority.json; a ForeverDB answer not seen in Forever is foreverdb-unseen. */
export const SOURCES = Object.freeze({
  learned: 'learned',
  game: 'observed',
  wowhead: 'wowhead-page',
  questie: 'questie',
  foreverdb: 'foreverdb',
  players: 'eglink',
});
const UNSEEN = 'foreverdb-unseen';
const CONSENSUS_NAME = {
  ...Object.fromEntries(Object.entries(SOURCES).map(([k, v]) => [v, k])),
  [UNSEEN]: 'foreverdb',
};
const authorityName = (source, candidate) =>
  source === 'foreverdb' && candidate.seen !== true ? UNSEEN : SOURCES[source];
const AUTHORITY = loadAuthority();

/** Map percent within which two spots agree (research section 5). */
export const RADIUS = 3;
/** A dropped-by or contained-in row below this share of loots is not an item source. */
export const MIN_SOURCE_SHARE = 0.01;
/** Source pages read per objective item when the quest page maps no spot for it. */
const MAX_SOURCE_PAGES = 3;
/** Quests between progress lines and checkpoint writes. */
export const PROGRESS_EVERY = 50;
/** Days before a page whose fetch failed permanently is tried again, unless the quest's inputs change first. */
export const RETRY_DAYS = 7;
/**
 * A read stopped by --cache-only, --dry-run, a credit limit, a failed credit check or another run holding the ledger
 * lock: no failure of the page, so it is not recorded.
 */
const STOPPED =
  /--cache-only|--dry-run|at or below the floor|budget of \d+ credits is spent|daily cap of \d+ credits is spent|firecrawl credit check failed|could not take .*\.lock/;
/** tools/web.mjs codes for a url Wowhead has no page at. */
const NOT_FOUND_CODE = /^(HTTP_404|HTTP_410|NOT_FOUND)$/;
/** A failure reason as committed to checked.json: each absolute file path cut to its file name. */
export const portableReason = (reason) =>
  reason
    .replace(/(?<![A-Za-z])[A-Za-z]:[\\/][^\s'"]*/g, (p) => p.split(/[\\/]/).at(-1))
    .replace(/(^|[\s'"(])\/(?:[^\s'"/]+\/)+([^\s'"/]+)/g, '$1$2')
    .replaceAll(`${WOWHEAD}/`, '');

const WOWHEAD = 'https://www.wowhead.com/forever';
/** A page as committed data names it: 'quest=30', or null for a url of another site. */
const pageId = (url) => (url.startsWith(`${WOWHEAD}/`) ? url.slice(WOWHEAD.length + 1) : null);
const DAY = 86400000;
const TOOLTIP = 'https://nether.wowhead.com/forever/tooltip/quest';
const FOREVERDB = 'https://api.foreverdb.net/api/v1/quests';

/** A fetched page or response that is not what its parser reads: the run fails, never silently. */
export class ParseError extends Error {}

/** Wowhead's own answer that it has no such entity: an absence of the source, not a failed read. */
export class NotFoundError extends Error {}

const round = (n) => Number(n.toFixed(4));
const pct = ([x, y], uiMapId) => ({ uiMapId, x: round(x / 100), y: round(y / 100) });
const ENTITIES = {
  '&nbsp;': ' ',
  '&amp;': '&',
  '&quot;': '"',
  '&#39;': "'",
  '&#039;': "'",
  '&lt;': '<',
  '&gt;': '>',
};
const decode = (s) => s.replace(/&(?:nbsp|amp|quot|#0?39|lt|gt);/g, (m) => ENTITIES[m]);
const stripTags = (html) => {
  let text = html.replace(/<br\s*\/?>/gi, '\n');
  let prev;
  do {
    prev = text;
    text = text.replace(/<[^>]+>/g, '');
  } while (text !== prev);
  return text;
};
const plain = (html) =>
  decode(stripTags(html))
    .replace(/[ \t]+/g, ' ')
    .replace(/ *\n */g, '\n')
    .trim();
const hash = (s) => createHash('sha256').update(s).digest('hex').slice(0, 16);

/** The JSON value (object or array) that opens at text[start]; strings may hold brackets. */
function jsonAt(text, start) {
  let depth = 0;
  let inString = false;
  for (let i = start; i < text.length; i += 1) {
    const c = text[i];
    if (inString) {
      if (c === '\\') i += 1;
      else if (c === '"') inString = false;
    } else if (c === '"') inString = true;
    else if (c === '[' || c === '{') depth += 1;
    else if (c === ']' || c === '}') {
      depth -= 1;
      if (depth === 0) return JSON.parse(text.slice(start, i + 1));
    }
  }
  throw new ParseError(`unterminated JSON at ${start}`);
}

/** QuestieDB support/Forever/Zones/areaIdToUiMapId.lua as area id -> uiMapId (Wowhead zone ids are area ids). */
export function areaMap(lua) {
  const map = new Map();
  for (const m of lua.matchAll(/^\s*\[(\d+)\]\s*=\s*(\d+)\s*,/gm))
    if (Number(m[2])) map.set(Number(m[1]), Number(m[2]));
  return map;
}

/**
 * nether.wowhead.com quest tooltip JSON -> { name, text, requirements: [{name, count}], hash }. A Firecrawl read is
 * markdown with the JSON in a json fence. Throws NotFoundError on `{"error":"Entity not found"}`.
 */
export function parseTooltip(json) {
  let data;
  try {
    data = JSON.parse(/^```(?:json)?\n([\s\S]*)\n```$/.exec(json.trim())?.[1] ?? json);
  } catch {
    throw new ParseError('Wowhead tooltip is not JSON');
  }
  if (data?.error === 'Entity not found') throw new NotFoundError('tooltip: Entity not found');
  if (typeof data?.name !== 'string' || typeof data.tooltip !== 'string')
    throw new ParseError('Wowhead tooltip has no name and tooltip');
  const body = plain(data.tooltip.replace(/^<table>.*?<\/table>/, ''));
  const [text, reqs = ''] = body.split(/\n?Requirements:\n?/);
  const requirements = reqs
    .split('\n')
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

const LINK_KINDS = {
  item: 'item',
  npc: 'npc',
  object: 'object',
  faction: 'reputation',
  spell: 'spell',
};
const MAPPER_KINDS = { 1: 'npc', 2: 'object' };

function topRows(html, start) {
  const rows = [];
  const tag = /<(\/?)(table|tr)\b[^>]*>/g;
  tag.lastIndex = start;
  let depth = 0;
  let open = -1;
  for (let m = tag.exec(html); m; m = tag.exec(html)) {
    const [, close, name] = m;
    if (name === 'table') depth += close ? -1 : 1;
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
  const td = row.slice(row.indexOf('<td'));
  if (/\(Provided\)|>Provided</.test(td) || /class="money/.test(td)) return null;
  const qty = /data-icon-list-quantity="(\d+)"/.exec(row);
  const count = qty ? Number(qty[1]) : null;
  if (/id="npcgroup-\d+"/.test(td)) {
    const heading =
      /<a class="disclosure[^"]*"[^>]*>([\s\S]*?)<\/a>\s*(?:&nbsp;|\s)*\((\d+)\)/.exec(td);
    const group = [...new Set([...td.matchAll(/\/npc=(\d+)/g)].map((m) => Number(m[1])))];
    return {
      kind: 'npc',
      id: null,
      name: heading ? plain(heading[1]) : '',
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
    td.replace(/<span class="icon-list-quantity-wrapper"[\s\S]*?<\/span>\s*\)?\s*<\/span>/, ''),
  )
    .replace(/\s*\(\d+\)\s*$/, '')
    .trim();
  const icon = /<a href="[^"]*\/(item|npc|object|faction|spell)=(\d+)[^"]*"/.exec(row);
  if (icon) return { kind: LINK_KINDS[icon[1]], id: Number(icon[2]), name, count };
  return name ? { kind: 'event', id: null, name, count } : null;
}

const addedEnds = (info) =>
  new Set(
    (info.envChange?.lines ?? [])
      .map((l) => /^Quest givers: adds Ends at (.+)$/.exec(l)?.[1])
      .filter(Boolean),
  );

/**
 * A Wowhead quest page's raw HTML -> { id, name, objectives: [{kind, id, name, count, group?}], start, end, sources }.
 * start/end: { kind, id, name, points } (points from the page's map, [] when it has none), the first on the map, except
 * an end its Forever change log adds ('Quest givers: adds Ends at <name>'); a start stays the first, since an added
 * giver serves other races; such an end sets endAdded. sources: the map's
 * per-objective spots, [{ kind, id, name, item, points }]. Points are { uiMapId, x, y } in 0-1 map units; a zone
 * `areas` (areaMap) lacks keeps no points.
 */
export function parseQuestPage(html, areas) {
  const g = /\$\.extend\(g_quests\[(\d+)\],\s*/.exec(html);
  if (!g) throw new ParseError('not a Wowhead quest page: no g_quests entry');
  const info = jsonAt(html, g.index + g[0].length);
  const h1 = html.indexOf('<h1');
  const description = html.indexOf('>Description<', h1);
  const table = html.indexOf('<table class="icon-list">', h1);
  const objectives = [];
  if (table >= 0 && (description < 0 || table < description)) {
    const grouped = new Set();
    for (const row of topRows(html, table)) {
      const o = objectiveRow(row);
      if (!o || (o.kind === 'npc' && grouped.has(o.id))) continue;
      for (const id of o.group ?? []) grouped.add(id);
      objectives.push(o);
    }
  }
  const listed = { start: [], end: [] };
  const sources = [];
  const mapper = /new Mapper\(/.exec(html);
  if (mapper) {
    const data = jsonAt(html, mapper.index + mapper[0].length);
    for (const [area, zone] of Object.entries(data.objectives ?? {})) {
      const uiMapId = areas.get(Number(area));
      for (const p of (zone.levels ?? []).flat()) {
        const points = uiMapId
          ? (p.coords ?? (p.coord ? [p.coord] : [])).map((c) => pct(c, uiMapId))
          : [];
        const kind = MAPPER_KINDS[p.type] ?? 'npc';
        if (p.point === 'start' || p.point === 'end') {
          const list = listed[p.point];
          const prior = list.find((e) => e.id === p.id);
          if (prior) prior.points.push(...points);
          else list.push({ kind, id: p.id, name: p.name, points });
        } else if (p.item || p.point === 'requirement' || p.point === 'sourcerequirement') {
          sources.push({ kind, id: p.id, name: p.name, item: p.item ?? null, points });
        }
      }
    }
  }
  const added = listed.end.find((e) => addedEnds(info).has(e.name));
  const ends = { start: listed.start[0] ?? null, end: added ?? listed.end[0] ?? null };
  for (const [which, icon] of [
    ['start', 'quest-start'],
    ['end', 'quest-end'],
  ]) {
    if (ends[which]) continue;
    const m = new RegExp(
      `\\[icon name=${icon}\\][^\\[]*\\[url=\\\\?/forever\\\\?/(npc|object|item)=(\\d+)[^\\]]*\\]([^\\[]+)\\[`,
    ).exec(html);
    if (m) ends[which] = { kind: LINK_KINDS[m[1]], id: Number(m[2]), name: m[3], points: [] };
  }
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

/**
 * g_mapperData of an object or NPC page -> [{ uiMapId, x, y }] (0-1 map units). Wowhead leaves g_mapperData out of an
 * NPC or object page whose spawns it does not map (location unknown, or inside an instance): that page is no spots.
 */
export function parseMapperData(html) {
  const m = /g_mapperData\s*=\s*/.exec(html);
  if (!m && /\$\.extend\(g_(?:npcs|objects)\[\d+\]/.test(html)) return [];
  if (!m) throw new ParseError('page has no g_mapperData');
  const data = jsonAt(html, m.index + m[0].length);
  return Object.values(data)
    .flat()
    .flatMap((z) =>
      (z.coords ?? []).filter(([x, y]) => x !== 0 || y !== 0).map((c) => pct(c, z.uiMapId)),
    );
}

/** Every `new Listview({... id: '<id>' ... data: [...]})` of a page -> { <id>: rows }; calls whose data is a variable are skipped. */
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

const SOURCE_VIEWS = { 'contained-in-object': 'object', 'dropped-by': 'npc' };

/** An item page's sources: contained-in-object and dropped-by rows with a real share of loots, sorted. */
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

const fdbPoint = (end) => {
  const e = end.location && typeof end.location === 'object' ? end.location : end;
  const uiMapId = e.uiMapId ?? e.uiMapID ?? e.mapId;
  if (!Number.isFinite(uiMapId) || !Number.isFinite(e.x) || !Number.isFinite(e.y)) return [];
  return e.x > 1 || e.y > 1
    ? [pct([e.x, e.y], uiMapId)]
    : [{ uiMapId, x: round(e.x), y: round(e.y) }];
};
const fdbEnd = (list) => {
  const e = (Array.isArray(list) ? list : list ? [list] : [])[0];
  const id = e?.id ?? e?.npcId ?? e?.objectId;
  if (!Number.isFinite(id)) return null;
  const type = e.type ?? e.kind ?? '';
  const kind =
    e.objectId !== undefined || /object/i.test(type)
      ? 'object'
      : /^item$/i.test(type)
        ? 'item'
        : 'npc';
  return {
    kind,
    id,
    ...(typeof e.name === 'string' && e.name && { name: e.name }),
    points: fdbPoint(e),
  };
};

/**
 * A ForeverDB quest response -> { seen, start, end }. Its shape is UNVERIFIED (the docs list starts, ends and chain),
 * so anything unrecognised reads as no data: seen is true or false only when the record states it, else null.
 */
export function parseForeverDb(json) {
  let data;
  try {
    data = JSON.parse(json);
  } catch {
    throw new ParseError('ForeverDB response is not JSON');
  }
  const r = data?.data ?? data?.quest ?? data ?? {};
  const flag = [r.seenInForever, r.knownInForever, r.seen, r.observed].find(
    (v) => typeof v === 'boolean',
  );
  const source = typeof r.source === 'string' ? r.source : '';
  const seen =
    flag ?? (/classic|cmangos/i.test(source) ? false : /forever/i.test(source) ? true : null);
  return { seen, start: fdbEnd(r.starts ?? r.start), end: fdbEnd(r.ends ?? r.end) };
}

const QUESTIE_KINDS = {
  creature: 'npc',
  killcredit: 'npc',
  item: 'item',
  object: 'object',
  event: 'event',
  reputation: 'reputation',
  spell: 'spell',
};
const GAME_KINDS = {
  monster: 'npc',
  item: 'item',
  object: 'object',
  event: 'event',
  reputation: 'reputation',
  spell: 'spell',
};
const norm = textKey;
const sameName = (a, b) => sameValue('name', a ?? '', b ?? '');
const byKindId = (a, b) =>
  a.kind < b.kind
    ? -1
    : a.kind > b.kind
      ? 1
      : (a.id ?? 0) - (b.id ?? 0) || norm(a.name).localeCompare(norm(b.name));
export const objectiveKey = (o) => `${o.kind}:${o.id}`;
const points = (list) =>
  (list ?? [])
    .filter((p) => Number.isFinite(p.uiMapId))
    .map((p) => ({ uiMapId: p.uiMapId, x: round(p.x), y: round(p.y) }));

/** A data/quests row -> the common shape. Its objective `count` is deliberately not read (see the header). */
export function fromQuestie(row) {
  const objectives = (row.objectives ?? []).map((o) => ({
    kind: QUESTIE_KINDS[o.kind] ?? o.kind,
    id: o.id ?? null,
    name: o.name ?? o.text ?? '',
    ...(o.kind === 'killcredit' && o.npcs?.length && { group: o.npcs }),
  }));
  const locations = {};
  const sources = {};
  for (const o of row.objectives ?? []) {
    if (o.id == null) continue;
    const key = objectiveKey({ kind: QUESTIE_KINDS[o.kind] ?? o.kind, id: o.id });
    if (o.points?.length) locations[key] = points(o.points);
    if (o.kind === 'item' && o.npcs?.length)
      sources[o.id] = o.npcs.map((id) => ({ kind: 'npc', id })).sort(byKindId);
  }
  const end = (list, givers) =>
    list?.length
      ? { kind: null, id: null, points: points(list), ...(givers?.length && { givers }) }
      : undefined;
  return {
    objectives,
    start: end(row.starts, row.starters),
    end: end(row.ends, row.finishers),
    locations,
    itemSources: sources,
    sourceItems: row.sourceItems ?? [],
    vendorItems: row.vendorItems ?? [],
    given: row.given ?? null,
  };
}

export async function questieSourceItems(addonsDir) {
  const { loadQuestieDB } = await import('./questie.mjs');
  const { globalAsJson } = await import('./lua.mjs');
  const { lua } = await loadQuestieDB(addonsDir, { faction: 'Horde' });
  try {
    await lua.doString(`__s = {} local Q, I = LibQuestieDB.Quest, LibQuestieDB.Item for _, id in ipairs(Q.GetAllIds()) do
      local list, sold = {}, {} local one = Q.Get(id, "sourceItemId") if type(one) == "number" and one > 0 then list[#list + 1] = one end
      for _, it in ipairs(Q.Get(id, "requiredSourceItems") or {}) do list[#list + 1] = it end
      for _, it in ipairs((Q.Get(id, "objectives") or {})[3] or {}) do
        local vendors = I.Get(it[1], "vendors") if vendors and #vendors > 0 then sold[#sold + 1] = it[1] end
      end
      if #list > 0 or #sold > 0 then __s[tostring(id)] = { sourceItems = list, vendorItems = sold, given = one } end end`);
    const rows = Object.entries((await globalAsJson(lua, '__s')) ?? {});
    return new Map(
      rows.map(([id, r]) => [
        Number(id),
        {
          sourceItems: Object.values(r.sourceItems ?? {}),
          vendorItems: Object.values(r.vendorItems ?? {}),
          given: r.given || null,
        },
      ]),
    );
  } finally {
    lua.global.close();
  }
}

const unionPoints = (a = [], b = []) => [
  ...a,
  ...b.filter((p) => !a.some((q) => q.uiMapId === p.uiMapId && q.x === p.x && q.y === p.y)),
];
const unionIds = (a = [], b = []) => [...new Set([...a, ...b])];

export function questieRows(maps) {
  const rows = new Map();
  for (const m of maps) {
    for (const q of m.quests ?? []) {
      const prior = rows.get(q.id);
      rows.set(
        q.id,
        prior
          ? {
              ...prior,
              starts: unionPoints(prior.starts, q.starts),
              ends: unionPoints(prior.ends, q.ends),
              starters: unionIds(prior.starters, q.starters),
              finishers: unionIds(prior.finishers, q.finishers),
            }
          : q,
      );
    }
  }
  return rows;
}

/**
 * A data/observed/quests.json entry -> the common shape. The game gives no ids; each objective takes the id of the
 * same-kind objective another source names the same, else stays id-less and is compared by name.
 */
export function fromGame(entry, named = []) {
  const objectives = (entry.objectives ?? []).map((o) => {
    const kind = GAME_KINDS[o.type] ?? o.type;
    const name = String(o.text ?? '')
      .replace(/:\s*\d+\s*\/\s*\d+\s*$/, '')
      .replace(/\s+slain$/i, '')
      .trim();
    const match = named.find((n) => n.kind === kind && n.id != null && sameName(n.name, name));
    return {
      kind,
      id: match?.id ?? null,
      name,
      count: Number.isFinite(o.numRequired) ? o.numRequired : null,
    };
  });
  const poi = entry.poi && Number.isFinite(entry.poi.uiMapId) ? points([entry.poi]) : null;
  return { objectives, poi };
}

/** Objective lists differ: a (kind, id) one side lacks, or both give a count and the counts differ. Id-less entries count only against the game. */
export function compareObjectives(a, b, { byName = false } = {}) {
  if (!a || !b) return undefined;
  const use = (list) => list.filter((o) => o.id != null || byName);
  const left = use(a);
  const right = use(b).map((r, at) => ({ r, at }));
  const diffs = [];
  const order = [];
  for (const o of left) {
    const i = right.findIndex(
      ({ r }) =>
        r.kind === o.kind &&
        (o.id != null && r.id != null ? o.id === r.id : sameName(o.name, r.name)),
    );
    if (i < 0) {
      diffs.push(`only-first ${o.kind}:${o.id ?? norm(o.name)}`);
      continue;
    }
    const [{ r, at }] = right.splice(i, 1);
    order.push(at);
    if (Number.isFinite(o.count) && Number.isFinite(r.count) && o.count !== r.count)
      diffs.push(`count ${o.kind}:${o.id ?? norm(o.name)} ${o.count}/${r.count}`);
  }
  for (const { r } of right) diffs.push(`only-second ${r.kind}:${r.id ?? norm(r.name)}`);
  if (!diffs.length && order.some((at, i) => i > 0 && at < order[i - 1])) diffs.push('order');
  return diffs.length > 0;
}

/** Two spot lists agree when any pair on the same uiMapId lies within RADIUS map percent; empty lists do not compare. */
export function comparePoints(a, b) {
  if (!a?.length || !b?.length) return undefined;
  const near = a.some((p) =>
    b.some(
      (q) =>
        p.uiMapId === q.uiMapId &&
        Math.hypot((p.x - q.x) * 100, (p.y - q.y) * 100) <= RADIUS + 1e-9,
    ),
  );
  return !near;
}

/** Start or end: the NPC/object id differs, or the spots disagree (same id beyond the radius, or no id on one side). */
export function compareEndpoint(a, b) {
  if (!a || !b) return undefined;
  const giver = (named, listed) =>
    named.kind === 'npc' && named.id != null && listed.givers?.includes(named.id);
  if (giver(a, b) || giver(b, a)) return false;
  if (a.id != null && b.id != null && (a.id !== b.id || a.kind !== b.kind)) return true;
  return comparePoints(a.points, b.points);
}

/** Item source sets of (kind, id) differ. */
export function compareSources(a, b) {
  if (!a?.length || !b?.length) return undefined;
  const key = (l) => l.map(objectiveKey).sort().join(',');
  return key(a) !== key(b);
}

export const COMPARE = {
  objectives: compareObjectives,
  location: comparePoints,
  itemSource: compareSources,
  start: compareEndpoint,
  end: compareEndpoint,
};

const fieldKind = (field) => field.split(':')[0];
const citation = ({ url, file }) => {
  const page = url && pageId(url);
  if (page) return { page };
  return url ? { url } : { file };
};

/**
 * Picks the winner of one field by its data/authority.json rule (type quest). `original`: { <source>: { value,
 * url|file, checkedAt, seen? } }. Returns { winner, value, disagree: [sources], override|null, tieBreak, unresolved,
 * lowConfidence } or null when no source has a value; an override is written when the winner changes the rule's
 * baseline (QuestieDB). An unresolved field has no winner (null) and its override is { unresolved: true, candidates:
 * { <source>: value } }, which carries no value a consumer could take. With `uiMaps` (tools/forever/maps.mjs
 * uiMapTypes), start, end and location fields set wide-map points aside first (zonePositions; start and end share points
 * by kind and id); a winner left with wide points only is lowConfidence (WIDE_ONLY), marked on its override, which
 * tools/plan.mjs leaves out. A baseline with wide points only that took the winner's zone points is overridden by the
 * winner, as it agrees with the winner only through them. An override's `others` keep each source's value as given.
 * `seenAt` gives the places (map units) the NPC or object of a start or end was seen at (betterPlaced).
 */
export function decide(field, original, authority = AUTHORITY, uiMaps = null, seenAt = () => []) {
  const kind = fieldKind(field);
  const { candidates, wideOnly, borrowed } = zoned(kind, original, uiMaps);
  const has = Object.fromEntries(
    Object.entries(candidates)
      .filter(([s, c]) => SOURCES[s] && c?.value !== undefined && c?.value !== null)
      .map(([s, c]) => [authorityName(s, c), c]),
  );
  const compare = (a, b) =>
    COMPARE[kind](has[a].value, has[b].value, { byName: a === SOURCES.game || b === SOURCES.game });
  const rule = ruleFor(authority, 'quest', kind);
  const d = vet(rule, has, compare);
  if (!d) return null;
  const present = d.ranked.map((s) => CONSENSUS_NAME[s]);
  if (d.unresolved) {
    const values = Object.fromEntries(present.map((s) => [s, original[s].value]));
    return {
      winner: null,
      value: null,
      disagree: present,
      override: { unresolved: true, candidates: values },
      tieBreak: null,
      unresolved: true,
    };
  }
  const winner = CONSENSUS_NAME[d.winner];
  const same = ENDPOINTS.has(kind)
    ? present.filter((s) => s !== winner).map((s) => candidates[s].value)
    : [];
  const filled = filledEndpoint(candidates[winner].value, same, rule.fillPoints);
  const placedBy = ENDPOINTS.has(kind)
    ? betterPlaced(filled, winner, present, candidates, seenAt)
    : null;
  const value = placedBy ? { ...filled, points: candidates[placedBy].value.points } : filled;
  const disagree = d.disagree.map((s) => CONSENSUS_NAME[s]);
  const lowConfidence = wideOnly.has(winner) ? WIDE_ONLY : null;
  const base = rule.baseline && CONSENSUS_NAME[rule.baseline];
  let override = null;
  if (d.changesBaseline || borrowed.has(base) || placedBy) {
    const c = candidates[winner];
    const others = Object.fromEntries(
      present.filter((s) => s !== winner).map((s) => [s, original[s].value]),
    );
    override = {
      value,
      source: winner,
      ...(placedBy && { placedBy }),
      ...citation(c),
      checkedAt: c.checkedAt,
      others,
      ...(lowConfidence && { lowConfidence }),
    };
  }
  return {
    winner,
    value,
    disagree,
    override,
    tieBreak: d.tieBreak,
    unresolved: false,
    lowConfidence,
  };
}

const ENDPOINTS = new Set(['start', 'end']);

/**
 * The source whose spots an endpoint takes instead of its winner's: who gives a quest and where that NPC or object stands
 * are two facts, so the best source naming the same one places it when it was seen (`seenAt`) within RADIUS of that
 * source's spots and never by the winner's, the two stand apart, and those spots are on one map: spots on several do not
 * say which is this quest's. Null when the winner's own spots stand.
 */
function betterPlaced(value, winner, present, candidates, seenAt) {
  if (!TARGET_KINDS.has(value?.kind) || value.id == null) return null;
  const seen = seenAt(value);
  if (comparePoints(seen, value.points) === false) return null;
  const oneMap = (points) => new Set((points ?? []).map((p) => p.uiMapId)).size === 1;
  return (
    present.find(
      (s) =>
        s !== winner &&
        oneMap(candidates[s].value.points) &&
        candidates[s].value.id === value.id &&
        candidates[s].value.kind === value.kind &&
        comparePoints(candidates[s].value.points, value.points) === true &&
        comparePoints(seen, candidates[s].value.points) === false,
    ) ?? null
  );
}
const POSITION_SHAPES = {
  start: {
    pointsOf: (v) => v.points,
    withPoints: (v, points) => ({ ...v, points }),
    identity: (v) => (v.id == null ? null : `${v.kind}:${v.id}`),
  },
  location: { pointsOf: (v) => v, withPoints: (_, points) => points },
};
POSITION_SHAPES.end = POSITION_SHAPES.start;

/** The candidates of a position field with wide-map points set aside (tools/forever/maps.mjs zonePositions); others unchanged. */
function zoned(kind, candidates, uiMaps) {
  const shape = uiMaps && POSITION_SHAPES[kind];
  if (!shape) return { candidates, wideOnly: new Set(), borrowed: new Set() };
  const present = Object.entries(candidates).filter(([, c]) => c?.value != null);
  const z = zonePositions(Object.fromEntries(present.map(([s, c]) => [s, c.value])), uiMaps, shape);
  return {
    candidates: {
      ...candidates,
      ...Object.fromEntries(present.map(([s, c]) => [s, { ...c, value: z.candidates[s] }])),
    },
    wideOnly: z.wideOnly,
    borrowed: z.borrowed,
  };
}

/**
 * A winning start or end with what losing sources naming the same entity (kind and id) add: the first name when the
 * winner has none and, with `fillPoints`, their spots beyond RADIUS of every spot already kept. The winner's own
 * kind, id and spots are never replaced.
 */
export function filledEndpoint(winner, losers, fillPoints = false) {
  if (winner?.id == null) return winner;
  const twins = losers.filter((v) => v && v.id === winner.id && v.kind === winner.kind);
  if (!twins.length) return winner;
  const out = { ...winner };
  if (!out.name) {
    const name = twins.find((v) => v.name)?.name;
    if (name) out.name = name;
  }
  if (fillPoints) {
    const points = [...(out.points ?? [])];
    for (const p of twins.flatMap((v) => v.points ?? []))
      if (comparePoints([p], points) !== false) points.push(p);
    out.points = points;
  }
  return out;
}

function show(kind, v) {
  if (v == null) return '-';
  if (kind === 'objectives')
    return (
      v
        .map(
          (o) =>
            `${o.kind}:${o.id ?? norm(o.name).replace(/ /g, '_')}${Number.isFinite(o.count) ? `x${o.count}` : ''}`,
        )
        .join(',') || 'none'
    );
  if (kind === 'location')
    return (
      v
        .slice(0, 2)
        .map((p) => `${p.uiMapId}@${(p.x * 100).toFixed(1)},${(p.y * 100).toFixed(1)}`)
        .join(';') + (v.length > 2 ? `;+${v.length - 2}` : '')
    );
  if (kind === 'itemSource') return v.map(objectiveKey).join(',');
  return `${v.kind ?? '?'}:${v.id ?? '?'}@${show('location', v.points)}`;
}

/**
 * An objectives override from a source that names objectives by id (a web page) keeps QuestieDB's id-less ones (an
 * event: explore, escort), which no such page lists, after its own, as QuestieDB lists them last. The game's list is
 * the whole quest log, so it stays as it is.
 */
function withIdless(override, questie = [], tooltip = null) {
  if (override.source === 'game') return override;
  const rows = (name) => Math.max(1, tooltip?.filter((r) => sameName(r.name, name)).length ?? 0);
  const has = (o) => override.value.filter((w) => sameName(w.name, o.name)).length >= rows(o.name);
  const kept = questie.filter((o) => o.id == null && !has(o));
  return kept.length ? { ...override, value: [...override.value, ...kept] } : override;
}

const TARGET_KINDS = new Set(['npc', 'object']);
const nameWords = (name) =>
  new Set(
    norm(name ?? '')
      .split(/[^a-z0-9']+/)
      .filter((w) => w.length >= 4)
      .map((w) => w.replace(/'s$/, '').replace(/s$/, '')),
  );
const sharesWord = (a, b) => {
  const words = nameWords(b);
  return [...nameWords(a)].some((w) => words.has(w));
};

/**
 * The page's objectives, each with no id, or an id that cannot be its target, matched to the quest database's. A page
 * credits a kill the game scripts to the quest's own giver or taker (`givers`, { kind, id, name }): such a row, when it does
 * not name him, takes the one target left that shares a word with it.
 */
export function pageObjectives(
  rows,
  questie = [],
  { spawnless = [], tooltip = null, sourceItems = [], givers = [] } = {},
) {
  const used = new Set();
  const free = (test) => questie.findIndex((x, i) => !used.has(i) && test(x));
  const copy = (x, o) => ({
    kind: x.kind,
    id: x.id,
    name: x.name,
    ...(Number.isFinite(o.count) && { count: o.count }),
  });
  const unlisted = (o) =>
    o.kind === 'event' && tooltip?.length > 0 && !tooltip.some((r) => sameName(r.name, o.name));
  const page = rows.filter(
    (o) =>
      !unlisted(o) &&
      !(
        o.kind === 'item' &&
        sourceItems.includes(o.id) &&
        !questie.some((x) => x.kind === 'item' && x.id === o.id)
      ),
  );
  const out = page.map((o) => ({ ...o }));
  const filled = new Set();
  for (const o of out) {
    const i = o.id == null ? -1 : free((x) => x.id === o.id && x.kind === o.kind);
    if (i >= 0) used.add(i);
  }
  const listedRows = (name) => tooltip?.filter((r) => sameName(r.name, name)).length ?? 0;
  out.forEach((o, k) => {
    if (o.group) {
      const i = free(
        (x) =>
          x.kind === 'npc' &&
          x.id != null &&
          (o.group.includes(x.id) || x.group?.some((m) => o.group.includes(m))),
      );
      const { group: _, ...rest } = o;
      out[k] = i >= 0 ? { ...copy(questie[i], o), name: o.name } : { ...rest, kind: 'event' };
      if (i >= 0) used.add(i);
      filled.add(k);
    } else if (o.id != null && !questie.some((x) => x.id === o.id && x.kind === o.kind)) {
      const credited = givers.some(
        (g) => objectiveKey(g) === objectiveKey(o) && g.name && !sharesWord(g.name, o.name),
      )
        ? questie
            .map((_, i) => i)
            .filter(
              (i) =>
                !used.has(i) &&
                questie[i].id != null &&
                TARGET_KINDS.has(questie[i].kind) &&
                sharesWord(questie[i].name, o.name),
            )
        : [];
      if (credited.length === 1) {
        used.add(credited[0]);
        out[k] = copy(questie[credited[0]], o);
        return;
      }
      const i = free((x) => x.id == null && sameName(x.name, o.name));
      if (i < 0 || listedRows(o.name) > 1) return;
      used.add(i);
      if (spawnless.includes(objectiveKey(o))) out[k] = copy(questie[i], o);
    }
  });
  const open = () => out.map((_, k) => k).filter((k) => page[k].id == null && !filled.has(k));
  const pair = (k, i) => {
    used.add(i);
    out[k] = copy(questie[i], out[k]);
    filled.add(k);
  };
  for (const k of open()) {
    const i = free((x) => sameName(x.name, out[k].name));
    if (i >= 0) pair(k, i);
  }
  for (const k of open()) {
    const hits = questie
      .map((_, i) => i)
      .filter((i) => !used.has(i) && sharesWord(questie[i].name, out[k].name));
    if (hits.length === 1) pair(k, hits[0]);
  }
  const left = questie.map((_, i) => i).filter((i) => !used.has(i));
  open()
    .slice(0, left.length)
    .forEach((k, j) => {
      pair(k, left[j]);
    });
  return out;
}

/**
 * An objective whose NPC or object Wowhead maps no spawn for (`spawnless`, a kill-credit dummy such as npc 10541) takes
 * the kind and id of the QuestieDB target with spots that stands for it, keeping its own name and count: the only
 * open target that shares a name word with it and with no other NPC or object objective of the list. Returns { override, lines }.
 */
function retarget(override, questie, spawnless, questId) {
  if (!questie || !spawnless?.length) return { override, lines: [] };
  const own = new Set(questie.objectives.filter((o) => o.id != null).map(objectiveKey));
  const taken = new Set(override.value.filter((o) => o.id != null).map(objectiveKey));
  const open = questie.objectives.filter(
    (o) =>
      TARGET_KINDS.has(o.kind) &&
      o.id != null &&
      !taken.has(objectiveKey(o)) &&
      questie.locations[objectiveKey(o)]?.length,
  );
  const unmatched = override.value.filter(
    (o) => TARGET_KINDS.has(o.kind) && o.id != null && !own.has(objectiveKey(o)),
  );
  const dummies = unmatched.filter((o) => spawnless.includes(objectiveKey(o)));
  const pairs = new Map();
  for (const d of dummies) {
    const hits = open.filter((o) => sharesWord(d.name, o.name));
    if (
      hits.length === 1 &&
      override.value.filter((x) => TARGET_KINDS.has(x.kind) && sharesWord(x.name, hits[0].name))
        .length === 1
    )
      pairs.set(d, hits[0]);
  }
  if (!pairs.size) return { override, lines: [] };
  const lines = [...pairs].map(
    ([d, o]) =>
      `quest=${questId} field=objectives target ${objectiveKey(d)}->${objectiveKey(o)} reason="no Wowhead spawns; QuestieDB's target has ${questie.locations[objectiveKey(o)].length}"`,
  );
  const value = override.value.map((w) =>
    pairs.has(w)
      ? { ...w, kind: pairs.get(w).kind, id: pairs.get(w).id, wowhead: objectiveKey(w) }
      : w,
  );
  return { override: { ...override, value }, lines };
}

/**
 * A start or end an item stands for (the item starts or ends the quest) and that maps no spot of its own is placed where
 * the item comes from: `itemSpots[itemId]` = { from: [{kind, id, name}], points }, the sources on its Wowhead item page.
 */
function placedItem(e, itemSpots) {
  const spots = e?.kind === 'item' && !e.points?.length ? itemSpots[e.id] : undefined;
  return spots?.points?.length ? { ...e, from: spots.from, points: spots.points } : e;
}

const PLAYERS_FILE = 'data/forever/out/eglink/quest.jsonl';

/** An observed seenAt as an ISO date: the game writes time() (epoch seconds); 0 or none is no date. */
const seenDate = (seenAt) =>
  typeof seenAt === 'number'
    ? seenAt > 0
      ? new Date(seenAt * 1000).toISOString()
      : null
    : (seenAt ?? null);

const percent = (p) => ({ uiMapId: p.uiMapId, x: p.x * 100, y: p.y * 100 });
const unit = (p) => ({ uiMapId: p.uiMapId, x: share(p.x), y: share(p.y) });

/** Nothing collected: every place stands and no witness speaks. */
const NO_EVIDENCE = {
  redrawn: new Map(),
  placesOf: () => [],
  seenAt: () => [],
  guideAt: () => [],
  sourcesOf: () => [],
};

/** Percent of loots a part must turn up in for its source to be a place to go for it: one in twenty. */
const PART_CHANCE = 5;
const PLACED_BY = { vendor: 'npc', drop: 'npc', object: 'object' };

/**
 * Where a quest's item that nobody drops or sells is had, in map units, or null: what the quest's own item `q.given`
 * holds, where the quest starts; what the player makes, where its parts come from (the quest's other source items), as
 * long as each part has a place to go for it.
 */
export function madeAt(itemId, q, evidence) {
  const from = evidence.sourcesOf(itemId);
  if (q.given && from.some((s) => s.kind === 'item' && s.id === q.given))
    return q.start?.points ?? null;
  if (!from.length || from.some((s) => s.kind !== 'craft')) return null;
  const parts = q.sourceItems
    .filter((id) => id !== q.given)
    .map((id) =>
      evidence
        .sourcesOf(id)
        .filter(
          (s) =>
            PLACED_BY[s.kind] &&
            (s.chance === undefined ? s.kind === 'vendor' : s.chance >= PART_CHANCE),
        )
        .flatMap((s) => evidence.placesOf(PLACED_BY[s.kind], s.id)),
    );
  if (!parts.length || parts.some((places) => !places.length)) return null;
  return [
    ...new Map(
      parts
        .flat()
        .map(unit)
        .map((p) => [`${p.uiMapId}:${p.x}:${p.y}`, p]),
    ).values(),
  ];
}

/** A page's `points` with those on a zone's Classic Era map put on the new one (tools/forever/frames.mjs), by the places (map percent) other sources give. */
function onNewMaps(points, others, redrawn) {
  if (!points?.some((p) => redrawn.has(p.uiMapId))) return points;
  return withoutEraCopies(
    points.map((p, i) => ({ ...percent(p), i })),
    others,
    redrawn,
  ).map((p) => points[p.i] ?? unit(p));
}

/** `value` with each list of map points naming a spot once: several sources of one item often stand at the same one. */
export function spotsOnce(value) {
  if (Array.isArray(value)) {
    if (!value.length || !value.every((p) => Number.isFinite(p?.x) && Number.isFinite(p?.y)))
      return value.map(spotsOnce);
    return [...new Map(value.map((p) => [`${p.uiMapId}:${p.x}:${p.y}`, p])).values()];
  }
  if (value && typeof value === 'object')
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, spotsOnce(v)]));
  return value;
}

/**
 * The quest database's objectives in the order the players' clients recorded (`order`, an area trigger as 'event'), the
 * quest log's own: the database lists its events last (96476, 96301). Null when they hold different objectives or agree.
 */
export function inClientOrder(objectives = [], order = []) {
  const key = (o) => (o.id == null ? 'event' : objectiveKey(o));
  const left = [...objectives];
  const out = order.map((k) => {
    const i = left.findIndex((o) => key(o) === k);
    return i < 0 ? null : left.splice(i, 1)[0];
  });
  return left.length || out.includes(null) || out.every((o, i) => o === objectives[i]) ? null : out;
}

const byMapOver = (points, baseline = []) => [
  ...points,
  ...baseline.filter((p) => !points.some((w) => w.uiMapId === p.uiMapId)),
];

/**
 * Decides every field of one quest. `wowhead` is the parsed quest page plus { url, checkedAt, items: {itemId:
 * {sources, url, checkedAt}}, spots: {key: {points, url, checkedAt}}, spawnless: [key of an
 * objective NPC or object whose read page maps no spawn] } or null; `game` an observed entry or null;
 * `questie` a data/quests row or null; `foreverdb` { seen, start, end, url, checkedAt } or null; `itemSpots` where each
 * item that starts or ends the quest comes from (placedItem); `players` (tools/forever/eglink.mjs objectivePlaces) where
 * an objective no other source places moved on, unused when the quest database places every target it lists (the route keeps
 * those: tools/route.mjs withOverrides); `uiMaps` the client's map types for decide. An end the page's
 * Forever change log adds (endAdded) ranks ForeverDB's end as unseen, since ForeverDB carries Classic givers (CMaNGOS).
 * `evidence` (tools/forever/evidence.mjs with `redrawn`, tools/forever/frames.mjs) moves the page's points off the zones'
 * Classic maps and says whether anyone stood where the page places a giver or taker.
 */
export function decideQuest({
  questId,
  wowhead,
  game,
  questie,
  foreverdb,
  players = null,
  itemSpots = {},
  uiMaps = null,
  tooltip = null,
  evidence = NO_EVIDENCE,
  observedFile = 'data/observed/quests.json',
}) {
  const q = questie ? fromQuestie(questie) : null;
  const named = [...(wowhead?.objectives ?? []), ...(q?.objectives ?? [])];
  const givers = [wowhead?.start, wowhead?.end].filter((e) => e?.id != null);
  const listed = wowhead
    ? pageObjectives(wowhead.objectives, q?.objectives, {
        spawnless: wowhead.spawnless,
        tooltip,
        sourceItems: q?.sourceItems.filter((id) => id === q.given || !players?.wants?.includes(id)),
        givers,
      })
    : [];
  const g = game ? fromGame(game, named) : null;
  const wh = wowhead ? { url: wowhead.url, checkedAt: wowhead.checkedAt } : null;
  const gm = game ? { file: observedFile, checkedAt: seenDate(game.seenAt) } : null;
  const qs = questie ? { file: 'data/quests (QuestieDB)', checkedAt: null } : null;
  const fields = {};
  const placed = (points, refs, near = []) =>
    onNewMaps(
      points,
      [
        ...refs.flatMap((e) =>
          e?.id != null && TARGET_KINDS.has(e.kind) ? evidence.placesOf(e.kind, e.id) : [],
        ),
        ...near.map(percent),
      ],
      evidence.redrawn,
    );
  const holders = (itemId) =>
    evidence
      .sourcesOf(itemId)
      .filter((s) => PLACED_BY[s.kind])
      .map((s) => ({ kind: PLACED_BY[s.kind], id: s.id }));
  const onMaps = (e, near) =>
    e?.points?.length
      ? { ...e, points: placed(e.points, e.kind === 'item' ? (e.from ?? []) : [e], near) }
      : e;
  fields.objectives = {
    game: g && { value: g.objectives, ...gm },
    wowhead: listed.length > 0 && { value: listed, ...wh },
    questie: q && { value: q.objectives, ...qs },
  };
  for (const end of ['start', 'end']) {
    fields[end] = {
      wowhead: wowhead?.[end] && {
        value: onMaps(placedItem(wowhead[end], itemSpots), q?.[end]?.points),
        ...wh,
      },
      questie: q?.[end] && { value: q[end], ...qs },
      foreverdb: foreverdb?.[end] && {
        value: placedItem(foreverdb[end], itemSpots),
        seen: end === 'end' && wowhead?.endAdded ? false : foreverdb.seen,
        url: foreverdb.url,
        checkedAt: foreverdb.checkedAt,
      },
    };
  }
  const ownPlaced =
    Boolean(questie?.objectives?.length) && questie.objectives.every((o) => o.points?.length);
  const keyed = new Map();
  for (const o of [
    ...(wowhead?.objectives ?? []),
    ...(q?.objectives ?? []),
    ...(g?.objectives ?? []),
  ])
    if (o.id != null) keyed.set(objectiveKey(o), o);
  for (const [key, o] of [...keyed].sort(([a], [b]) => a.localeCompare(b))) {
    const spot = wowhead?.spots?.[key];
    const sold = o.kind === 'item' && q?.vendorItems.includes(o.id);
    const sourced =
      o.kind === 'item' &&
      (wowhead?.items?.[o.id]?.sources?.length > 0 || q?.itemSources[o.id]?.length > 0);
    const made =
      o.kind === 'item' && q && wowhead && !ownPlaced && !sold && !sourced
        ? madeAt(o.id, q, evidence)
        : null;
    fields[`location:${key}`] = {
      game: g?.poi && keyed.size === 1 ? { value: g.poi, ...gm } : undefined,
      wowhead:
        spot?.points?.length && !sold
          ? {
              value: placed(
                spot.points,
                [
                  o,
                  ...(wowhead.items?.[o.id]?.sources ?? []),
                  ...(o.kind === 'item' ? holders(o.id) : []),
                ],
                q?.locations[key],
              ),
              url: spot.url,
              checkedAt: spot.checkedAt,
            }
          : made?.length
            ? { value: made, url: pageUrl('item', o.id), checkedAt: wowhead.checkedAt }
            : undefined,
      questie: q?.locations[key] && { value: q.locations[key], ...qs },
      players:
        !ownPlaced && !sold && !sourced && players?.spots[key]
          ? { value: players.spots[key], file: PLAYERS_FILE, checkedAt: players.checkedAt }
          : undefined,
    };
    if (o.kind === 'item') {
      const item = wowhead?.items?.[o.id];
      fields[`itemSource:${o.id}`] = {
        wowhead:
          item?.sources?.length && !sold
            ? { value: item.sources, url: item.url, checkedAt: item.checkedAt }
            : undefined,
        questie: q?.itemSources[o.id] && { value: q.itemSources[o.id], ...qs },
      };
    }
  }
  const seenAt = (field) => (e) =>
    [...evidence.seenAt(e.kind, e.id), ...evidence.guideAt(questId, field)].map(unit);
  const lines = [];
  const overrides = {};
  for (const [field, candidates] of Object.entries(fields)) {
    const d = decide(
      field,
      Object.fromEntries(Object.entries(candidates).filter(([, c]) => c)),
      AUTHORITY,
      uiMaps,
      seenAt(field),
    );
    if (!d) continue;
    const kind = fieldKind(field);
    if (d.disagree.length || d.override || d.tieBreak) {
      const values = Object.entries(candidates)
        .filter(([, c]) => c?.value != null)
        .map(([s, c]) => `${s}=${show(kind, c.value)}`)
        .join(' ');
      lines.push(
        `quest=${questId} field=${field} ${d.disagree.length ? 'disagree' : 'differs'} winner=${d.winner}${d.override ? ' override=yes' : ''}${d.tieBreak ? ` tiebreak="${d.tieBreak}"` : ''}${d.unresolved ? ' unresolved=yes' : ''}${d.lowConfidence ? ' lowConfidence=yes' : ''} ${values}`,
      );
    }
    if (d.override && kind === 'objectives' && !d.unresolved) {
      const t = retarget(
        withIdless(d.override, q?.objectives, tooltip),
        q,
        wowhead?.spawnless,
        questId,
      );
      lines.push(...t.lines);
      overrides[field] = t.override;
    } else if (
      d.override &&
      kind === 'location' &&
      d.winner === 'wowhead' &&
      !d.override.lowConfidence
    ) {
      overrides[field] = {
        ...d.override,
        value: byMapOver(d.override.value, candidates.questie?.value),
      };
    } else if (d.override) overrides[field] = d.override;
  }
  const ordered = overrides.objectives ? null : inClientOrder(q?.objectives, players?.order);
  if (ordered)
    overrides.objectives = {
      value: ordered,
      source: 'players',
      file: PLAYERS_FILE,
      checkedAt: players.checkedAt,
      others: { questie: q.objectives },
    };
  return { lines, overrides: spotsOnce(overrides) };
}

/** JSON with object keys sorted (numeric-looking keys ascend numerically), two-space indent, final newline. */
export function stableJson(value) {
  const sort = (v) => {
    if (Array.isArray(v)) return v.map(sort);
    if (v && typeof v === 'object') {
      const keys = Object.keys(v).sort((a, b) =>
        /^\d+$/.test(a) && /^\d+$/.test(b) ? Number(a) - Number(b) : a < b ? -1 : a > b ? 1 : 0,
      );
      return Object.fromEntries(keys.map((k) => [k, sort(v[k])]));
    }
    return v;
  };
  return `${JSON.stringify(sort(value), null, 2)}\n`;
}

const questUrl = (id) => `${WOWHEAD}/quest=${id}`;
const pageUrl = (kind, id) => `${WOWHEAD}/${kind}=${id}`;
const headerDate = (text) => /^fetchedAt: (.+)$/m.exec(text)?.[1] ?? null;

/**
 * One consensus run. deps: { questIds, questie: Map id->row, observed: {id: entry}, questieVersion, state: {id:
 * {tooltipHash, questieVersion}}, existing: overrides object, read(url, { raw, maxAgeDays }) -> { via, text }
 * (tools/web.mjs fetchPage), cached(url, raw) -> boolean, foreverdb(id) -> json text | null (itself null: no ForeverDB data),
 * areas, maxPages, merge, every, progress(line), checkpoint({ overrides, state }), tooltipMaxAgeDays (default 1),
 * tooltipFresh (Set of quest ids whose tooltip is read again now), uiMaps (decide; null: continent points stand) }. Every `every` quests and after
 * the last, progress gets `progress done=<n>/<total> pages=<p> credits=<c> failed=<f>` and checkpoint the results so far.
 * Returns { lines, overrides, state, code }.
 */
export async function runConsensus(deps) {
  const {
    questIds,
    questie,
    observed = {},
    questieVersion,
    state = {},
    existing = {},
    read,
    cached,
    foreverdb = null,
    areas,
    maxPages = Infinity,
    merge = false,
    now = () => null,
    players = null,
    every = PROGRESS_EVERY,
    progress = null,
    checkpoint = null,
    tooltipMaxAgeDays = 1,
    tooltipFresh = null,
    uiMaps = null,
    evidence,
  } = deps;
  const lines = [];
  const overrides = merge ? { ...existing } : {};
  const nextState = { ...state };
  let code = 0;
  let pagesRead = 0;
  let credits = 0;
  const spent = (got) => {
    if (got.via === 'firecrawl') credits += 1;
    return got;
  };
  let failures = 0;
  const readPages = new Set();
  const failedNow = new Map();
  if (!foreverdb)
    lines.push(
      'skipped source=foreverdb reason="no ForeverDB quests from tools/forever/foreverdb.mjs"',
    );
  if (!uiMaps)
    lines.push(
      'skipped rule=zone-positions reason="no UiMap table from tools/forever/db2.mjs; continent points stand"',
    );

  /**
   * A raw Wowhead page: cached unless `force`; null (logged, `quest.unread` set) when the page budget, a credit
   * limit, a failed fetch or a recorded failure still waiting for its retry stops it. `quest`: { questId, prior,
   * changed, inputs, failed, unread }.
   */
  const page = async (quest, url, force) => {
    const { questId } = quest;
    const fresh = force && !readPages.has(url);
    if (!fresh && cached(url, true))
      return spent(await read(url, { raw: true, maxAgeDays: Infinity }));
    const recorded = failedNow.get(url) ?? quest.prior?.failed?.[pageId(url)];
    const sameInputs =
      recorded &&
      !quest.changed &&
      recorded.tooltipHash === quest.inputs.tooltipHash &&
      recorded.questieVersion === quest.inputs.questieVersion;
    const waits =
      sameInputs &&
      failureClass({
        code: recorded.code,
        reason: recorded.reason,
        transient: recorded.transient,
      }) === 'permanent' &&
      Date.parse(now()) - Date.parse(recorded.at) < RETRY_DAYS * DAY;
    if (failedNow.has(url) || waits) {
      quest.failed[pageId(url)] = recorded;
      quest.unread = true;
      lines.push(
        `quest=${questId} skipped source=wowhead page=${url} reason="failed ${recorded.at}: ${recorded.reason}; ${waits ? `tried again after ${RETRY_DAYS} days or when the quest's inputs change` : 'tried again next run'}"`,
      );
      return null;
    }
    if (pagesRead >= maxPages) {
      quest.unread = true;
      lines.push(
        `quest=${questId} skipped source=wowhead page=${url} reason="page budget of ${maxPages} spent"`,
      );
      return null;
    }
    try {
      const got = await read(url, { raw: true, maxAgeDays: 0 });
      if (got.via !== 'cache') pagesRead += 1;
      readPages.add(url);
      return spent(got);
    } catch (error) {
      quest.unread = true;
      lines.push(`quest=${questId} skipped source=wowhead page=${url} reason="${error.message}"`);
      if (!STOPPED.test(error.message)) {
        failures += 1;
        const record = {
          at: now(),
          reason: portableReason(error.message),
          ...(error.code && { code: error.code }),
          ...quest.inputs,
        };
        failedNow.set(url, record);
        quest.failed[pageId(url)] = record;
      }
      return null;
    }
  };

  /** The spots of the first MAX_SOURCE_PAGES of `from` ([{kind, id}]), one { points, url, checkedAt } per page read. */
  const sourceSpots = async (quest, what, from, force) => {
    if (from.length > MAX_SOURCE_PAGES)
      lines.push(
        `quest=${quest.questId} skipped source=wowhead ${what} pages=${from.length - MAX_SOURCE_PAGES} reason="only the first ${MAX_SOURCE_PAGES} source pages are read"`,
      );
    const spots = [];
    for (const s of from.slice(0, MAX_SOURCE_PAGES)) {
      const sp = await page(quest, pageUrl(s.kind, s.id), force);
      if (sp)
        spots.push({
          points: parseMapperData(rawBody(sp.text)),
          url: pageUrl(s.kind, s.id),
          checkedAt: headerDate(sp.text),
        });
    }
    return spots;
  };

  /** Where an item that starts or ends a quest comes from: { from, points } off its item page, or null unread. */
  const itemSpots = async (quest, itemId, what, force) => {
    const itemPage = await page(quest, pageUrl('item', itemId), force);
    if (!itemPage) return null;
    const from = itemSources(rawBody(itemPage.text));
    const spots = await sourceSpots(quest, what, from, force);
    return { from: from.slice(0, MAX_SOURCE_PAGES), points: spots.flatMap((s) => s.points) };
  };

  const ids = [...new Set(questIds)].sort((a, b) => a - b);
  let done = 0;
  for (const questId of ids) {
    try {
      const row = questie.get(questId) ?? null;
      const game = observed[questId] ?? null;
      let tip = null;
      let absent = false;
      try {
        const t = spent(
          await read(`${TOOLTIP}/${questId}`, {
            raw: false,
            maxAgeDays: tooltipFresh?.has(questId) ? 0 : tooltipMaxAgeDays,
          }),
        );
        tip = parseTooltip(rawBody(t.text));
      } catch (error) {
        if (error instanceof ParseError) throw error;
        absent =
          error instanceof NotFoundError ||
          NOT_FOUND_CODE.test(
            error.code === 'RECENTLY_FAILED' ? (error.failure?.code ?? '') : (error.code ?? ''),
          );
        lines.push(
          absent
            ? `quest=${questId} skipped source=wowhead reason="Wowhead has no quest ${questId} (${portableReason(error.message)})"`
            : `quest=${questId} skipped source=wowhead-tooltip reason="${error.message}"`,
        );
      }
      const prior = state[questId];
      const isNew = !cached(questUrl(questId), true);
      const redone = !isNew && tip && prior && prior.tooltipHash !== tip.hash;
      const changed = redone || (!isNew && tip && prior && prior.questieVersion !== questieVersion);
      const force = isNew || Boolean(redone);
      const why = isNew
        ? 'new'
        : changed
          ? prior?.tooltipHash !== tip.hash
            ? 'tooltip-changed'
            : 'questie-changed'
          : 'cached';
      const quest = {
        questId,
        prior,
        changed: Boolean(changed),
        inputs: { tooltipHash: tip?.hash ?? null, questieVersion },
        failed: {},
        unread: false,
      };
      let wowhead = null;
      const got = absent ? null : await page(quest, questUrl(questId), force);
      if (got) {
        wowhead = {
          ...parseQuestPage(rawBody(got.text), areas),
          url: questUrl(questId),
          checkedAt: headerDate(got.text),
          items: {},
          spots: {},
          spawnless: [],
        };
        if (wowhead.id !== questId)
          throw new Error(`quest page ${questUrl(questId)} is quest ${wowhead.id}`);
        for (const o of wowhead.objectives) {
          const key = objectiveKey(o);
          const mapped = wowhead.sources.filter(
            (s) => (o.kind === 'item' ? s.item === o.name : s.id === o.id) && s.points.length,
          );
          if (mapped.length)
            wowhead.spots[key] = {
              points: mapped.flatMap((s) => s.points),
              url: wowhead.url,
              checkedAt: wowhead.checkedAt,
            };
          let from = [];
          if (o.kind === 'item') {
            const itemPage = await page(quest, pageUrl('item', o.id), force);
            if (itemPage) {
              const sources = itemSources(rawBody(itemPage.text));
              wowhead.items[o.id] = {
                sources,
                url: pageUrl('item', o.id),
                checkedAt: headerDate(itemPage.text),
              };
              from = sources;
            }
          } else if ((o.kind === 'npc' || o.kind === 'object') && o.id != null) from = [o];
          if (mapped.length || !from.length) continue;
          const spots = await sourceSpots(quest, `objective=${key}`, from, force);
          const found = spots.filter((s) => s.points.length);
          if (found.length)
            wowhead.spots[key] = {
              points: found.flatMap((s) => s.points),
              url: found[0].url,
              checkedAt: found[0].checkedAt,
            };
          else if (
            TARGET_KINDS.has(o.kind) &&
            spots.length === Math.min(from.length, MAX_SOURCE_PAGES)
          )
            wowhead.spawnless.push(key);
        }
      }
      let fdb = null;
      if (foreverdb) {
        try {
          const text = await foreverdb(questId);
          fdb =
            text == null
              ? null
              : { ...parseForeverDb(text), url: `${FOREVERDB}/${questId}`, checkedAt: now() };
        } catch (error) {
          if (error instanceof ParseError) throw error;
          lines.push(`quest=${questId} skipped source=foreverdb reason="${error.message}"`);
        }
      }
      const unreadWithoutItemPages = quest.unread;
      const forceItemPages = got ? force : false;
      const items = {};
      for (const [which, e] of [wowhead?.start, wowhead?.end, fdb?.start, fdb?.end].map((x, i) => [
        i % 2 ? 'end' : 'start',
        x,
      ])) {
        if (e?.kind !== 'item' || e.points.length || e.id in items) continue;
        const spots = await itemSpots(quest, e.id, `${which}=item:${e.id}`, forceItemPages);
        if (spots) items[e.id] = spots;
      }
      quest.unread = unreadWithoutItemPages;
      const { failed: _, ...kept } = prior ?? {};
      const entry = got && tip ? { tooltipHash: tip.hash, questieVersion } : kept;
      if (Object.keys(quest.failed).length) entry.failed = quest.failed;
      if (Object.keys(entry).length) nextState[questId] = entry;
      else delete nextState[questId];
      const decided = decideQuest({
        questId,
        wowhead,
        game,
        questie: row,
        foreverdb: fdb,
        players: players?.get(questId) ?? null,
        itemSpots: items,
        uiMaps,
        tooltip: tip?.requirements ?? null,
        evidence,
      });
      lines.push(...decided.lines);
      const n = Object.keys(decided.overrides).length;
      lines.push(
        `quest=${questId} page=${wowhead ? why : 'none'} sources=${['game', 'wowhead', 'questie', 'foreverdb'].filter((_s, i) => [game, wowhead, row, fdb][i]).join(',') || 'none'} overrides=${n}`,
      );
      if (quest.unread && existing[questId]) overrides[questId] = existing[questId];
      else if (n) overrides[questId] = decided.overrides;
      else delete overrides[questId];
    } catch (error) {
      if (existing[questId]) overrides[questId] = existing[questId];
      code = 1;
      lines.push(`quest=${questId} failed reason="${error.message}"`);
    }
    done += 1;
    if (done % every === 0 || done === ids.length) {
      progress?.(
        `progress done=${done}/${ids.length} pages=${pagesRead} credits=${credits} failed=${failures}`,
      );
      checkpoint?.({ overrides, state: nextState });
    }
  }
  lines.push(
    `done quests=${new Set(questIds).size} overrides=${Object.keys(overrides).length} pages=${pagesRead} failed=${failures} code=${code}`,
  );
  return { lines, overrides, state: nextState, code };
}

/** QuestieDB's version from a TOC's `## Version:` line, or 'unknown'. */
export const questieVersionOf = (toc) => /^## Version:\s*(\S+)/m.exec(toc)?.[1] ?? 'unknown';

/** The quest ids of the installed guides. Compiled without the client's map frames: an id needs none, and with them a
 *  client patch that moved a map stops the compile. */
export const routeIds = (addons, maps, tally, compile = compileInstalled) =>
  routeQuestIds(compile(addons, maps, { frames: null }).guides, tally);

/** --all's quest ids: every QuestieDB quest, the route's and the game record's, once each, ascending. */
export const allQuestIds = ({ questie, route, observed }) =>
  [...new Set([...questie.keys(), ...route, ...Object.keys(observed).map(Number)])].sort(
    (a, b) => a - b,
  );

/** The --quest value as a quest id; throws unless it is a positive integer. */
export function questIdArg(value) {
  const id = /^\d+$/.test(value) ? Number(value) : NaN;
  if (!(id > 0))
    throw new Error(`--quest needs a positive integer quest id, got ${JSON.stringify(value)}`);
  return id;
}

const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;

function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}

async function main() {
  const { values: cli } = parseArgs({
    options: {
      quest: { type: 'string' },
      all: { type: 'boolean' },
      'tooltip-max-age': { type: 'string' },
      'tooltip-fresh': { type: 'string' },
      'dry-run': { type: 'boolean' },
      'cache-only': { type: 'boolean' },
      'max-pages': { type: 'string' },
      budget: { type: 'string' },
      config: { type: 'string' },
      data: { type: 'string' },
      observed: { type: 'string' },
      questie: { type: 'string' },
      out: { type: 'string' },
      foreverdb: { type: 'string' },
      players: { type: 'string' },
      'web-cache': { type: 'string' },
    },
  });
  if (cli.all) {
    await withRunLock(() => consensusMain(cli));
    return;
  }
  await consensusMain(cli);
}

async function consensusMain(cli) {
  const configPath = cli.config ?? join(repoRoot, 'tauracle.config.json');
  const config = readJson(configPath, {});
  const addons = config.wowRoot ? join(config.wowRoot, 'Interface', 'AddOns') : null;
  const vendored = join(addonRoot, 'Tauracle_QuestieDB');
  const questieDir =
    cli.questie ?? (existsSync(vendored) ? vendored : addons && join(addons, 'QuestieDB'));
  if (!questieDir || !existsSync(questieDir))
    throw new Error(
      `no QuestieDB: neither ${vendored} nor the install named by wowRoot in ${configPath}`,
    );
  const toc = ['Tauracle_QuestieDB.toc', 'QuestieDB_Forever.toc', 'QuestieDB.toc']
    .map((f) => join(questieDir, f))
    .find((p) => existsSync(p));
  const questieVersion = toc ? questieVersionOf(readFileSync(toc, 'utf8')) : 'unknown';
  const areas = areaMap(
    readFileSync(join(questieDir, 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), 'utf8'),
  );
  const maps = readQuestData(cli.data ?? join(repoRoot, 'data', 'quests'));
  if (!maps.length)
    throw new Error(
      `no QuestieDB quest data in ${cli.data ?? 'data/quests'} (node tools/questie.mjs)`,
    );
  const questie = questieRows(maps);
  if (addons && existsSync(join(addons, 'QuestieDB'))) {
    for (const [id, items] of await questieSourceItems(addons))
      if (questie.has(id)) questie.set(id, { ...questie.get(id), ...items });
  }
  const observedPath = cli.observed ?? join(repoRoot, 'data', 'observed', 'quests.json');
  const observed = readJson(observedPath, {});
  if (!existsSync(observedPath)) console.log(`skipped source=game reason="no ${observedPath}"`);
  if (cli.all && cli.quest !== undefined) throw new Error('--all and --quest exclude each other');
  let questIds;
  if (cli.quest !== undefined) questIds = [questIdArg(cli.quest)];
  else {
    if (!addons)
      throw new Error(
        `wowRoot missing in ${configPath}: the route's quest ids come from the installed RXPGuides`,
      );
    const tally = {};
    const route = routeIds(addons, maps, tally);
    if (tally.negative)
      console.log(
        `route ids normalized kind=negative elements=${tally.negative} (skip-if-missing form, read as the positive id)`,
      );
    if (tally.invalid)
      console.log(`route ids dropped kind=invalid elements=${tally.invalid} (no integer quest id)`);
    if (cli.all) {
      questIds = allQuestIds({ questie, route, observed });
      console.log(
        `inputs all questie=${questie.size} route=${route.length} observed=${Object.keys(observed).length} quests=${questIds.length}`,
      );
    } else {
      questIds = [...new Set([...route, ...Object.keys(observed).map(Number)])];
      console.log(
        `inputs route=${route.length} observed=${Object.keys(observed).length} quests=${questIds.length}`,
      );
    }
  }
  const webCache = cli['web-cache'];
  const live = {
    ...liveOptions(config),
    ...(webCache && { cacheRoot: webCache, rawCacheRoot: join(webCache, '.raw') }),
  };
  const budget = cli.budget ?? 'daily';
  const dryRun = Boolean(cli['dry-run']);
  const cacheOnly = dryRun || Boolean(cli['cache-only']);
  const cached = (url, raw) => {
    const { host, name } = slug(url, raw ? 'html' : 'md');
    return existsSync(join(raw ? live.rawCacheRoot : live.cacheRoot, host, name));
  };
  const read = async (url, { raw, maxAgeDays }) => {
    if (cacheOnly) {
      if (!cached(url, raw))
        throw new Error('not cached (--cache-only or --dry-run reads no network)');
      return fetchPage(url, { ...live, raw, maxAgeDays: Infinity, budget });
    }
    return fetchPage(url, { ...live, raw, maxAgeDays, budget });
  };
  const uiMaps = loadUiMapTypes({
    db2Dir: join(foreverRoot, 'out', 'db2'),
    rawCacheRoot: live.rawCacheRoot,
  });
  const evidence = {
    ...loadEvidence(cli.players && dirname(cli.players)),
    redrawn: installedRedrawn(cli.players && dirname(dirname(cli.players)), live),
  };
  if (!evidence.redrawn.size)
    console.log(
      'skipped rule=old-maps reason="no UiMapAssignment table from tools/forever/db2.mjs; page points on a zone\'s Classic map stand"',
    );
  const answers = questAnswers(cli.foreverdb);
  const foreverdb = answers && (async (id) => answers(id));
  const outDir = cli.out ?? join(repoRoot, 'data', 'overrides');
  const overridesPath = join(outDir, 'quests.json');
  const statePath = join(outDir, 'checked.json');
  const write = ({ overrides, state }) => {
    writeAtomic(overridesPath, stableJson(overrides));
    writeAtomic(statePath, stableJson(state));
  };
  const result = await runConsensus({
    questIds,
    questie,
    observed,
    questieVersion,
    areas,
    read,
    cached,
    foreverdb,
    uiMaps,
    evidence,
    players: objectivePlaces(cli.players),
    state: readJson(statePath, {}),
    existing: readJson(overridesPath, {}),
    merge: true,
    progress: (line) => console.log(line),
    checkpoint: dryRun ? null : write,
    maxPages: cli['max-pages'] === undefined ? Infinity : Number(cli['max-pages']),
    now: () => new Date().toISOString(),
    tooltipMaxAgeDays: cli['tooltip-max-age'] === undefined ? 1 : Number(cli['tooltip-max-age']),
    tooltipFresh: cli['tooltip-fresh'] ? new Set(readJson(cli['tooltip-fresh'], [])) : null,
  });
  for (const l of result.lines) console.log(l);
  if (dryRun) console.log('dry-run: wrote nothing');
  else {
    write(result);
    console.log(`wrote ${overridesPath}`);
  }
  process.exitCode = result.code;
}

if (import.meta.main) {
  main().catch((error) => {
    console.error(`consensus failed: ${error.stack}`);
    process.exitCode = 1;
  });
}
