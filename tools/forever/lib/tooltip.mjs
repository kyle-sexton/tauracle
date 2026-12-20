// Wowhead Forever tooltip JSON (https://nether.wowhead.com/forever/tooltip/<type>/<id>) -> contract fields
// (.work/tauracle/forever-contract.md), one parser per type in PARSERS. npc and object tooltips carry one zone (an
// AreaTable id) and its coordinates in 0-100 percent; they become spawns on the uiMap QuestieDB's areaIdToUiMapId.lua
// names for that zone, else stay under extra.coords. A field the tooltip does not state is absent.
import { ParseError, parseTooltip as parseQuestTooltip } from '../../consensus.mjs';

export const SOURCE = 'wowhead-tooltip';
export const TYPES = ['item', 'npc', 'object', 'quest', 'spell', 'zone'];
export const tooltipUrl = (type, id) => `https://nether.wowhead.com/forever/tooltip/${type}/${id}`;

const ENTITIES = {
  '&nbsp;': ' ',
  '&quot;': '"',
  '&#39;': "'",
  '&#039;': "'",
  '&lt;': '<',
  '&gt;': '>',
  '&amp;': '&',
};
const decode = (s) => s.replace(/&(?:nbsp|quot|#0?39|lt|gt|amp);/g, (m) => ENTITIES[m]);

function stripComments(html) {
  let out = html;
  let start = out.indexOf('<!--');
  while (start !== -1) {
    const close = out.indexOf('-->', start + 4);
    const bangClose = out.indexOf('--!>', start + 4);
    const hasBang = bangClose !== -1 && (close === -1 || bangClose < close);
    const end = hasBang ? bangClose : close;
    if (end === -1) {
      out = out.slice(0, start);
      break;
    }
    out = `${out.slice(0, start)}${out.slice(end + (hasBang ? 4 : 3))}`;
    start = out.indexOf('<!--');
  }
  return out;
}

function stripTags(html) {
  let text = stripComments(html).replace(/<br\s*\/?>|<\/?(?:td|th|tr|table|div)\b[^>]*>/gi, '\n');
  let prev;
  do {
    prev = text;
    text = text.replace(/<[^>]+>/g, '');
  } while (text !== prev);
  return text;
}

/** The tooltip's visible text, one line per row, cell, block or <br>. */
const lines = (html) =>
  decode(stripTags(html))
    .split('\n')
    .map((l) => l.replace(/\s+/g, ' ').trim())
    .filter(Boolean);

const num = (re, html) => {
  const m = re.exec(html);
  return m ? Number(m[1]) : undefined;
};

/** The object without its undefined values, empty objects and empty arrays; undefined when nothing is left. */
function compact(obj) {
  const out = Object.fromEntries(
    Object.entries(obj).filter(
      ([, v]) =>
        v !== undefined &&
        !(Array.isArray(v) && !v.length) &&
        !(v && typeof v === 'object' && !Array.isArray(v) && !Object.keys(v).length),
    ),
  );
  return Object.keys(out).length ? out : undefined;
}

const round2 = (n) => Number(n.toFixed(2));

/** { zoneIds, spawns } or { zoneIds, coords } from a tooltip's `map: { zone, coords: { <floor>: [[x, y], ...] } }`. */
export function mapFields(map, areas) {
  if (!map || !Number.isFinite(map.zone)) return {};
  const points = Object.values(map.coords ?? {})
    .flat()
    .filter((p) => Array.isArray(p) && p.length >= 2);
  const uiMapId = areas?.get(map.zone);
  if (!points.length) return { zoneIds: [map.zone] };
  if (!uiMapId) return { zoneIds: [map.zone], coords: { zone: map.zone, points } };
  return {
    zoneIds: [map.zone],
    spawns: points.map(([x, y]) => ({ uiMapId, x: round2(x), y: round2(y) })),
  };
}

function item(data) {
  const html = data.tooltip;
  const flags = lines((/<!--bo-->(.*?)<!--ue-->/s.exec(html) ?? [])[1] ?? '');
  const sc = /<!--scstart(\d+):(-?\d+)-->/.exec(html);
  const stats = {};
  for (const m of html.matchAll(/<!--stat\d+-->([+-]?\d+) ([^<]+)/g))
    stats[m[2].trim()] = Number(m[1]);
  const armor = num(/<!--amr-->(\d+) Armor/, html);
  if (armor !== undefined) stats.Armor = armor;
  const resists = (/<!--rs-->(.*?)<!--e-->/s.exec(html) ?? [])[1] ?? '';
  for (const m of resists.matchAll(/([+-]\d+) (\w+ Resistance)/g)) stats[m[2]] = Number(m[1]);
  const ratings = {};
  for (const m of html.matchAll(/<!--rtg(\d+)-->([+-]?\d+)/g)) ratings[m[1]] = Number(m[2]);
  const dmg = /<!--dmg-->(\d+) - (\d+)/.exec(html);
  const price = (/class="whtt-sellprice">(.*?)<\/div>/s.exec(html) ?? [])[1];
  const coin = (unit) => num(new RegExp(`class="money${unit}">(\\d+)<`), price ?? '') ?? 0;
  const text = lines(html);
  return {
    name: data.name,
    quality: Number.isInteger(data.quality) ? data.quality : undefined,
    itemLevel: num(/<!--ilvl-->(\d+)/, html),
    minLevel: num(/<!--rlvl-->(\d+)/, html),
    slot: (/<table width="100%"><tr><td>([^<]+)<\/td>/.exec(html) ?? [])[1]?.trim(),
    class: sc ? Number(sc[1]) : undefined,
    subclass: sc ? Number(sc[2]) : undefined,
    stats: compact(stats),
    extra: compact({
      icon: data.icon || undefined,
      bind: flags.find((l) => l.startsWith('Binds')),
      questItem: flags.includes('Quest Item') || undefined,
      unique: flags.some((l) => l.startsWith('Unique')) || undefined,
      damage: dmg ? { min: Number(dmg[1]), max: Number(dmg[2]) } : undefined,
      speed: num(/<!--spd-->([\d.]+)/, html),
      dps: num(/<!--dps-->\(([\d.]+) damage per second\)/, html),
      durability: num(/Durability (\d+) \/ \d+/, html),
      bagSlots: num(/(\d+) Slot /, html),
      maxStack: num(/Max Stack: (\d+)/, html),
      randomEnchantment: /&lt;Random enchantment&gt;/.test(html) || undefined,
      ratings: compact(ratings),
      effects: text.filter((l) => /^(Use|Equip|Chance on hit): /.test(l)),
      spells: [...new Set([...html.matchAll(/\/spell=(\d+)/g)].map((m) => Number(m[1])))],
      sellPrice: price ? coin('gold') * 10000 + coin('silver') * 100 + coin('copper') : undefined,
    }),
  };
}

/** Name line, optional title lines, `Level <n|a - b|??> <type> (<rank>)`, then any further lines. */
function npc(data, { areas }) {
  const text = lines(data.tooltip);
  const at = text.findIndex((l) => /^Level /.test(l));
  const lvl =
    at >= 0 ? /^Level (\?\?|\d+)(?: - (\d+))?(?: (.+?))?(?: \(([^)]+)\))?$/.exec(text[at]) : null;
  const known = lvl && lvl[1] !== '??';
  const { coords, ...where } = mapFields(data.map, areas);
  return {
    name: data.name,
    level: known ? Number(lvl[2] ?? lvl[1]) : undefined,
    minLevel: known && lvl[2] ? Number(lvl[1]) : undefined,
    ...where,
    extra: compact({
      title: at > 1 ? text.slice(1, at).join(' ') : undefined,
      creatureType: lvl?.[3],
      rank: lvl?.[4],
      lines: at >= 0 ? text.slice(at + 1) : text.slice(1),
      coords,
      completionCategory: data.completion_category,
    }),
  };
}

function object(data, { areas }) {
  const { coords, ...where } = mapFields(data.map, areas);
  return {
    name: data.name,
    ...where,
    extra: compact({ lines: lines(data.tooltip).slice(1), coords }),
  };
}

function quest(_data, _ctx, json) {
  const q = parseQuestTooltip(json);
  return {
    name: q.name,
    objectives: [
      ...(q.text ? [{ kind: 'text', text: q.text }] : []),
      ...q.requirements.map((r) =>
        compact({ kind: 'requirement', text: r.name, count: r.count ?? undefined }),
      ),
    ],
  };
}

function spell(data) {
  const desc = /<div class="q">(.*?)<\/div>/s.exec(data.tooltip);
  const text = lines(desc ? data.tooltip.replace(desc[0], '') : data.tooltip);
  const rank = text.map((l) => /^Rank (\d+)$/.exec(l)).find(Boolean);
  return {
    name: data.name,
    rank: rank ? Number(rank[1]) : undefined,
    minLevel: num(/Requires level (\d+)/i, data.tooltip),
    extra: compact({
      icon: data.icon || undefined,
      lines: text,
      description: desc ? lines(desc[1]).join(' ') : undefined,
    }),
  };
}

const FACTIONS = { Horde: 'H', Alliance: 'A' };

function zone(data) {
  const text = lines(data.tooltip);
  const lvl = text.map((l) => /^Level (\d+)(?:-(\d+))?$/.exec(l)).find(Boolean);
  const territory = text.map((l) => /^Territory: (.+)$/.exec(l)).find(Boolean)?.[1];
  return {
    name: data.name,
    minLevel: lvl?.[2] ? Number(lvl[1]) : undefined,
    level: lvl ? Number(lvl[2] ?? lvl[1]) : undefined,
    faction: FACTIONS[territory],
    extra: compact({
      zoneType: text.map((l) => /^Type: (.+)$/.exec(l)).find(Boolean)?.[1],
      territory,
    }),
  };
}

export const PARSERS = { item, npc, object, quest, spell, zone };

/** A tooltip response body -> contract fields; ParseError for a body that is not a tooltip (e.g. {"error": ...}). */
export function parseTooltipJson(type, json, ctx = {}) {
  const parser = PARSERS[type];
  if (!parser) throw new Error(`no tooltip parser for type ${type}`);
  let data;
  try {
    data = JSON.parse(json);
  } catch {
    throw new ParseError(`${type} tooltip is not JSON`);
  }
  if (typeof data?.name !== 'string' || typeof data.tooltip !== 'string')
    throw new ParseError(
      `${type} tooltip has no name and tooltip${data?.error ? ` (${data.error})` : ''}`,
    );
  return compact(parser(data, ctx, json));
}

export const toRecord = (type, id, json, hash, ctx) => ({
  id,
  type,
  source: SOURCE,
  fields: parseTooltipJson(type, json, ctx),
  hash,
});

/**
 * Wraps a tools/web.mjs `plain` request function: a 429 or 503 pauses every request through the wrapper for the
 * response's Retry-After (seconds or an HTTP date, when the function returns `retryAfter`) or else baseMs * 2^attempt,
 * then retries, up to `retries` times; the last response is returned as is.
 */
export function withBackoff(
  plain,
  {
    retries = 5,
    baseMs = 1000,
    maxMs = 300000,
    clock = Date.now,
    sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
    onBackoff = () => {},
  } = {},
) {
  let pausedUntil = 0;
  return async (url, init) => {
    for (let attempt = 0; ; attempt += 1) {
      const wait = pausedUntil - clock();
      if (wait > 0) await sleep(wait);
      const res = await plain(url, init);
      if ((res.status !== 429 && res.status !== 503) || attempt >= retries) return res;
      const header =
        res.retryAfter == null
          ? NaN
          : Number.isFinite(Number(res.retryAfter))
            ? Number(res.retryAfter) * 1000
            : Date.parse(res.retryAfter) - clock();
      const ms = Math.min(
        maxMs,
        Math.max(0, Number.isFinite(header) ? header : baseMs * 2 ** attempt),
      );
      pausedUntil = Math.max(pausedUntil, clock() + ms);
      onBackoff({
        url,
        status: res.status,
        attempt: attempt + 1,
        ms,
        retryAfter: res.retryAfter ?? null,
      });
    }
  };
}
