// Shared Wowhead Forever parsing and store helpers for tools/forever/lists.mjs and pages.mjs
// (contract: .work/tauracle/forever-contract.md).
//
// List pages carry their rows in one of three shapes: a `<script type="application/json"
// id="data.page.listPage.listviews">` array (objects, zones), a `new Listview({... data: [...]})` call (npcs, quests,
// factions), or `new Listview({... data: <name>})` with `var <name> = [...]` (items, spells, item sets). Row literals
// may use unquoted keys (`popularity:4968`), so they are read with looseJsonAt, never evaluated. A page lists at most
// 1,000 rows; a capped one says so with `_truncated` and a note "15,601 NPCs found (1,000 displayed)" or a
// `totalCount`. A page under the cap has no note: its total is its row count.
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { ParseError, parseListviews, parseMapperData } from '../../consensus.mjs';

export const sha256 = (text) => createHash('sha256').update(text).digest('hex');

/** End index (inclusive) of the bracketed value opening at text[start]; strings may hold brackets. */
function valueEnd(text, start) {
  let depth = 0;
  let quote = null;
  for (let i = start; i < text.length; i += 1) {
    const c = text[i];
    if (quote) {
      if (c === '\\') i += 1;
      else if (c === quote) quote = null;
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '[' || c === '{') depth += 1;
    else if (c === ']' || c === '}') {
      depth -= 1;
      if (depth === 0) return i;
    }
  }
  throw new ParseError(`unterminated value at ${start}`);
}

/** A JavaScript object or array literal as JSON text: unquoted keys quoted, '...' strings as "...". */
function toJson(literal) {
  let out = '';
  for (let i = 0; i < literal.length; i += 1) {
    const c = literal[i];
    if (c === '"' || c === "'") {
      let j = i + 1;
      let body = '';
      for (; literal[j] !== c; j += 1) {
        if (literal[j] === '\\') {
          body += literal[j + 1] === "'" ? "'" : literal[j] + literal[j + 1];
          j += 1;
        } else body += literal[j] === '"' ? '\\"' : literal[j];
      }
      out += `"${c === '"' ? literal.slice(i + 1, j) : body}"`;
      i = j;
    } else if (/[A-Za-z_$]/.test(c) && /[{,]\s*$/.test(out)) {
      const name = /^[A-Za-z_$][\w$]*/.exec(literal.slice(i))[0];
      out += /^\s*:/.test(literal.slice(i + name.length)) ? `"${name}"` : name;
      i += name.length - 1;
    } else out += c;
  }
  return out;
}

/** The JSON value (object or array) opening at text[start]. */
export function jsonAt(text, start) {
  return JSON.parse(text.slice(start, valueEnd(text, start) + 1));
}

/** The JavaScript object or array literal opening at text[start], read as data (never evaluated). */
export function looseJsonAt(text, start) {
  const literal = text.slice(start, valueEnd(text, start) + 1);
  try {
    return JSON.parse(literal);
  } catch {
    try {
      return JSON.parse(toJson(literal));
    } catch (error) {
      throw new ParseError(`not a data literal at ${start}: ${error.message}`);
    }
  }
}

/** The JSON argument of the first `<call>(` in html, or null when the page has no such call. */
export function callArgument(html, call) {
  const at = html.indexOf(`${call}(`);
  return at < 0 ? null : jsonAt(html, at + call.length + 1);
}

const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const key = (name) => `(?:"${name}"|\\b${name})\\s*:\\s*`;

/** Every listview of a page -> { <id>: { rows, note, truncated, totalCount } }; views whose data is not a literal or a `var` are skipped. */
export function listviews(html) {
  const views = {};
  const script = /<script type="application\/json" id="data\.page\.listPage\.listviews">/.exec(
    html,
  );
  if (script) {
    for (const v of jsonAt(html, script.index + script[0].length)) {
      if (Array.isArray(v.data))
        views[v.id] = {
          rows: v.data,
          note: v.note ?? null,
          truncated: Boolean(v._truncated),
          totalCount: v.totalCount ?? null,
        };
    }
  }
  for (const m of html.matchAll(/new Listview\(\{/g)) {
    const open = m.index + m[0].length - 1;
    const call = html.slice(open, valueEnd(html, open) + 1);
    const data = new RegExp(key('data')).exec(call);
    if (!data) continue;
    const head = call.slice(0, data.index);
    const id = new RegExp(`${key('id')}["']([^"']+)["']`).exec(head);
    if (!id || views[id[1]]) continue;
    const at = data.index + data[0].length;
    let rows = null;
    if (call[at] === '[') rows = looseJsonAt(call, at);
    else {
      const name = /^[A-Za-z_$][\w$]*/.exec(call.slice(at))?.[0];
      const decl = name && new RegExp(`\\bvar ${escapeRegex(name)}\\s*=\\s*\\[`).exec(html);
      if (decl && /^[A-Za-z_$][\w$]*\s*[,}]/.test(call.slice(at)))
        rows = looseJsonAt(html, decl.index + decl[0].length - 1);
    }
    if (!rows) continue;
    const note = new RegExp(`${key('note')}"([^"]*)"`).exec(head)?.[1] ?? null;
    const sprintf = new RegExp(`${key('note')}WH\\.sprintf\\([^,]+,\\s*(\\d+)`).exec(head);
    const totalCount = new RegExp(`${key('totalCount')}(\\d+)`).exec(head)?.[1] ?? sprintf?.[1];
    views[id[1]] = {
      rows,
      note,
      truncated: new RegExp(`${key('_truncated')}(?:1|true)`).test(head),
      totalCount: totalCount ? Number(totalCount) : null,
    };
  }
  return views;
}

/** The total a view states ("15,601 NPCs found", totalCount), else its row count when it is not capped. */
function viewTotal(view) {
  if (view.totalCount != null) return view.totalCount;
  const found = view.note && /^([\d,]+)\s.*\bfound\b/.exec(view.note);
  if (found) return Number(found[1].replace(/,/g, ''));
  if (view.truncated) throw new ParseError('a capped listview states no total');
  return view.rows.length;
}

/**
 * A Wowhead Forever list page -> { page, activeFilters: [{id, select, value}], rows, total, truncated }.
 * `viewId` is the list's listview (npcs, items, ...). A list page whose filter matches nothing has no listview: rows
 * [] and total 0. Anything else without the listview (a challenge page, another page) is a ParseError.
 */
export function parseListPage(html, viewId) {
  const filter = callArgument(html, 'Filter.init');
  const view = listviews(html)[viewId];
  const activeFilters = Array.isArray(filter?.activeFilters)
    ? filter.activeFilters.map(({ id, select, value }) => ({ id, select, value }))
    : [];
  if (!view) {
    if (filter?.page)
      return { page: filter.page, activeFilters, rows: [], total: 0, truncated: false };
    throw new ParseError(`no ${viewId} listview on the page`);
  }
  return {
    page: filter?.page ?? null,
    activeFilters,
    rows: view.rows,
    total: viewTotal(view),
    truncated: view.truncated,
  };
}

const SIDES = { 1: 'A', 2: 'H', 3: 'AH' };
const positive = (list) => {
  const ids = Array.isArray(list) ? list.filter((n) => Number.isFinite(n) && n > 0) : [];
  return ids.length ? ids : undefined;
};
const nonZero = (n) => (Number.isFinite(n) && n !== 0 ? n : undefined);

/** Contract field name -> how it reads from a list row, per type (row keys consumed so the rest goes to extra). */
const FIELDS = {
  npc: { level: 'maxlevel', minLevel: 'minlevel', zoneIds: ['location', positive] },
  object: { zoneIds: ['location', positive] },
  item: {
    itemLevel: 'level',
    minLevel: 'reqlevel',
    quality: 'quality',
    slot: 'slot',
    class: 'classs',
    subclass: 'subclass',
    classes: ['reqclass', nonZero],
    races: ['reqrace', nonZero],
    faction: ['side', (s) => SIDES[s]],
  },
  quest: {
    level: 'level',
    minLevel: 'reqlevel',
    faction: ['side', (s) => SIDES[s]],
    classes: ['reqclass', nonZero],
    races: ['reqrace', nonZero],
  },
  spell: { level: 'level', rank: 'rank', school: 'schools', classMask: ['reqclass', nonZero] },
  zone: { level: 'maxlevel', minLevel: 'minlevel' },
  faction: { faction: ['side', (s) => SIDES[s]] },
  itemset: {
    level: 'maxlevel',
    minLevel: 'minlevel',
    quality: 'quality',
    classes: ['reqclass', nonZero],
  },
};
const NOT_EXTRA = new Set(['id', 'name', 'popularity', 'envChange']);

/** One list row -> { id, type, source: 'wowhead-list', fields, hash }; hash is over the row without its popularity. */
export function listRecord(type, row) {
  const { popularity: _popularity, ...data } = row;
  const fields = { name: row.name };
  const used = new Set(NOT_EXTRA);
  for (const [field, spec] of Object.entries(FIELDS[type] ?? {})) {
    const [from, read = (v) => v] = Array.isArray(spec) ? spec : [spec];
    used.add(from);
    const value = row[from] === undefined || row[from] === null ? undefined : read(row[from]);
    if (value !== undefined) fields[field] = value;
  }
  if (row.envChange?.status) fields.envChange = row.envChange.status;
  const extra = {};
  if (row.displayName === row.name) used.add('displayName');
  for (const [k, v] of Object.entries(row)) if (!used.has(k)) extra[k] = v;
  if (row.envChange?.labels?.length) extra.envChangeLabels = row.envChange.labels;
  if (row.envChange?.lines?.length) extra.envChangeLines = row.envChange.lines;
  if (Object.keys(extra).length) fields.extra = extra;
  return { id: row.id, type, source: 'wowhead-list', fields, hash: sha256(JSON.stringify(data)) };
}

/** The page's listviews as { <id>: rows }: tools/consensus.mjs parseListviews, or listviews() where its strict JSON fails (unquoted keys). */
function entityViews(html) {
  try {
    return {
      rows: parseListviews(html),
      capped: Object.entries(listviews(html))
        .filter(([, v]) => v.truncated)
        .map(([id]) => id),
    };
  } catch {
    const views = listviews(html);
    return {
      rows: Object.fromEntries(Object.entries(views).map(([id, v]) => [id, v.rows])),
      capped: Object.entries(views)
        .filter(([, v]) => v.truncated)
        .map(([id]) => id),
    };
  }
}

const round2 = (n) => Number(n.toFixed(2));
const round4 = (n) => Number(n.toFixed(4));
const outOf = (r) => r.outof ?? r.modes?.['0']?.outof;
/** A loot row's chance in percent (4 decimals, so a 3-in-73,321 drop stays above 0), absent when the row has no count. */
const chance = (r) =>
  r.count > 0 && outOf(r) > 0 ? round4((r.count / outOf(r)) * 100) : undefined;
const withChance = (base, r) => {
  const c = chance(r);
  return c === undefined ? base : { ...base, chance: c };
};
const lootOf = (rows) => rows.map((r) => withChance({ itemId: r.id }, r));

/** g_mapperData -> [{ uiMapId, x, y }] in 0-100 percent (2 decimals), or undefined when the page has none. */
function spawnsOf(html) {
  if (!/g_mapperData\s*=/.test(html)) return undefined;
  return parseMapperData(html).map((p) => ({
    uiMapId: p.uiMapId,
    x: round2(p.x * 100),
    y: round2(p.y * 100),
  }));
}

const ITEM_SOURCES = {
  'dropped-by': 'drop',
  'sold-by': 'vendor',
  'reward-from-q': 'quest',
  'contained-in-object': 'object',
  'mined-from-object': 'object',
  'gathered-from-object': 'object',
  'created-by-spell': 'craft',
};
const ITEM_OTHER_SOURCES = [
  'contained-in-item',
  'pick-pocketed-from',
  'skinned-from',
  'disenchanted-from',
  'fished-in',
  'salvaged-from',
  'milled-from',
  'prospected-from',
];
const NPC_EXTRA_LOOT = ['pickpocketing', 'skinning', 'mining', 'herbalism', 'engineering'];
const OBJECT_EXTRA_LOOT = ['mining', 'herbalism', 'fishing'];
const TEACHES = ['teaches-ability', 'teaches-recipe'];

/** The entity a Wowhead page is about, from its canonical link: { type, id }, or null when the page has none. */
export function pageIdentity(html) {
  const m =
    /<link rel="canonical" href="https:\/\/www\.wowhead\.com\/(?:[a-z]+\/)?([a-z-]+)=(\d+)/.exec(
      html,
    );
  return m ? { type: m[1], id: Number(m[2]) } : null;
}

/** The fields a page gives for its type (contract names; site-specific lists under extra). Absent views give absent fields. */
export function parseEntityPage(type, html) {
  const { rows: views, capped } = entityViews(html);
  const fields = {};
  const extra = {};
  if (type === 'npc') {
    if (views.drops) fields.loot = lootOf(views.drops);
    if (views.sells) {
      fields.sells = views.sells.map((r) => r.id);
      // A sells row's `avail` (item pages say `stock`) is the vendor's stock; -1 is unlimited.
      extra.stock = views.sells.map((r) => {
        const stock = r.avail ?? r.stock;
        return {
          itemId: r.id,
          ...(stock !== undefined && { stock }),
          ...(r.cost !== undefined && { cost: r.cost }),
        };
      });
    }
    for (const id of NPC_EXTRA_LOOT) if (views[id]) extra[id] = lootOf(views[id]);
    const teaches = TEACHES.flatMap((view) =>
      (views[view] ?? []).map((r) => ({
        spellId: r.id,
        ...(r.trainingcost != null && { cost: r.trainingcost }),
        ...(r.learnedat > 0 && { skillAt: r.learnedat }),
      })),
    );
    if (teaches.length) fields.teaches = teaches;
  } else if (type === 'object') {
    if (views.contains) fields.contains = lootOf(views.contains);
    for (const id of OBJECT_EXTRA_LOOT) if (views[id]) extra[id] = lootOf(views[id]);
  } else if (type === 'item') {
    const sources = Object.entries(ITEM_SOURCES).flatMap(([view, kind]) =>
      (views[view] ?? []).map((r) => withChance({ kind, id: r.id }, r)),
    );
    if (sources.length) fields.sources = sources;
    const other = ITEM_OTHER_SOURCES.flatMap((view) =>
      (views[view] ?? []).map((r) => withChance({ view, id: r.id }, r)),
    );
    if (other.length) extra.otherSources = other;
  } else throw new ParseError(`no page parser for type ${type}`);
  if (type !== 'item') {
    const spawns = spawnsOf(html);
    if (spawns) fields.spawns = spawns;
  }
  const cappedHere = capped.filter((id) => views[id]);
  if (cappedHere.length) extra.cappedViews = cappedHere.sort();
  if (Object.keys(extra).length) fields.extra = extra;
  return fields;
}

/** Writes through a temporary file renamed into place (retrying a rename a peer briefly blocks on Windows). */
export function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.${randomBytes(4).toString('hex')}.tmp`;
  writeFileSync(tmp, text);
  for (let tries = 0; ; tries += 1) {
    try {
      renameSync(tmp, path);
      return;
    } catch (error) {
      if (!['EPERM', 'EACCES', 'EBUSY'].includes(error.code) || tries >= 20) {
        rmSync(tmp, { force: true });
        throw error;
      }
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 10);
    }
  }
}

export const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;

/** A .jsonl file -> Map id -> record (empty when the file is absent). */
export function readJsonl(path) {
  const map = new Map();
  if (!existsSync(path)) return map;
  for (const line of readFileSync(path, 'utf8').split('\n'))
    if (line.trim()) {
      const r = JSON.parse(line);
      map.set(r.id, r);
    }
  return map;
}

/** Records sorted by id as JSON lines; returns { text, hash }. */
export function jsonlText(records) {
  const text = [...records]
    .sort((a, b) => a.id - b.id)
    .map((r) => `${JSON.stringify(r)}\n`)
    .join('');
  return { text, hash: sha256(text) };
}

/** The manifest's missing ids: at most 1000 listed, plus their count. */
export const missingOf = (ids) => ({ missing: ids.slice(0, 1000), missingCount: ids.length });
