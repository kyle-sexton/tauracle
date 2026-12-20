// Value comparison for the Forever store and quest consensus (D53): two sources' values of one field that differ only
// in formatting compare equal; any other difference stays a disagreement. Comparison only: callers keep each source's
// original value, so the stored winner is the highest-precedence source's value as that source gave it.
//
// Per field type (a field is named by its last segment: `extra.sellPrice` is `sellPrice`, an array element or object
// property takes its own key or its array's name):
//   | type   | fields                                   | equal when                                                     |
//   |--------|------------------------------------------|----------------------------------------------------------------|
//   | text   | TEXT_FIELDS                              | textKey equal: case, whitespace, punctuation and quote styles  |
//   |        |                                          | ignored; a NAME_FIELDS value also drops a leading The/A/An     |
//   | code   | any other string                         | equal after trimming and collapsing whitespace (case kept)     |
//   | number | numbers, and strings that are a number   | equal as numbers: "1,400" is 1400, "1.50" is 1.5               |
//   | money  | MONEY_FIELDS                             | equal in copper: "40s 50c" is 4050                             |
//   | coords | x and y of an object with numeric x, y   | equal after rounding to the decimals of the coarser source     |
//   | set    | SET_FIELDS (arrays)                      | equal as multisets: order ignored                              |
// Arrays not in SET_FIELDS keep their order. Values whose normal forms are of different kinds (Wowhead's slot label
// "Main Hand" against db2's inventory type 21) are different encodings and are not compared at all.

/** Fields whose text is case-insensitive prose or a display name. */
export const TEXT_FIELDS = new Set([
  'name',
  'title',
  'text',
  'description',
  'lines',
  'effects',
  'uiMapName',
]);
/** Text fields that are names: a leading article is formatting ("The Barrens" and "Barrens"). */
export const NAME_FIELDS = new Set(['name', 'title', 'text', 'uiMapName']);
/** Fields holding an amount of money, in copper as a number or as a "1g 2s 3c" string. */
export const MONEY_FIELDS = new Set(['sellPrice', 'buyPrice', 'price', 'cost']);
/** Array fields that are sets: the order a source lists them in carries no meaning. */
export const SET_FIELDS = new Set([
  'zoneIds',
  'spawns',
  'sells',
  'loot',
  'contains',
  'sources',
  'objectives',
  'starts',
  'ends',
  'flags',
  'spells',
  'stock',
  'otherSources',
  'pickpocketing',
  'skinning',
  'mining',
  'herbalism',
  'engineering',
  'fishing',
  'cappedViews',
  'envChangeLabels',
]);

const kindOf = (v) => (v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v);
const leaf = (field) => field.slice(field.lastIndexOf('.') + 1);

/** Lower case, every run of characters other than a-z and 0-9 one space, trimmed: the name key consensus matches on. */
export const textKey = (s) =>
  String(s ?? '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
const ARTICLE = /^(?:the|a|an) (?=\S)/;

const NUMBER = /^[+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?$/;
const MONEY = /^(?:(\d+)\s*g(?:old)?)?\s*(?:(\d+)\s*s(?:ilver)?)?\s*(?:(\d+)\s*c(?:opper)?)?$/i;

/** A money string in copper, or undefined when the string is not one. */
export function copper(s) {
  const t = String(s).trim();
  const m = MONEY.exec(t);
  if (!t || !m || (m[1] === undefined && m[2] === undefined && m[3] === undefined))
    return undefined;
  return Number(m[1] ?? 0) * 10000 + Number(m[2] ?? 0) * 100 + Number(m[3] ?? 0);
}

const isPoint = (v) =>
  v &&
  typeof v === 'object' &&
  !Array.isArray(v) &&
  typeof v.x === 'number' &&
  typeof v.y === 'number';
const decimals = (n) => {
  const s = String(n);
  const e = /e-(\d+)$/.exec(s);
  if (e) return Number(e[1]);
  const dot = s.indexOf('.');
  return dot < 0 ? 0 : s.length - dot - 1;
};

/** The most decimals any x or y in the value is written with, or undefined when the value holds no point. */
function precisionOf(value) {
  if (isPoint(value)) return Math.max(decimals(value.x), decimals(value.y));
  if (value && typeof value === 'object') {
    const all = Object.values(value)
      .map(precisionOf)
      .filter((p) => p !== undefined);
    return all.length ? Math.max(...all) : undefined;
  }
  return undefined;
}

/** A canonical string for any normal form: object keys sorted. */
const key = (v) =>
  JSON.stringify(v, (_k, x) =>
    x && typeof x === 'object' && !Array.isArray(x)
      ? Object.fromEntries(
          Object.keys(x)
            .sort()
            .map((k) => [k, x[k]]),
        )
      : x,
  );

/** The normal form of one value of `field`; `places` is the decimals points are rounded to (undefined: as given). */
export function normalForm(field, value, places) {
  const name = leaf(field);
  if (typeof value === 'string') {
    const t = value.trim();
    if (MONEY_FIELDS.has(name)) {
      const c = copper(t);
      if (c !== undefined) return c;
    }
    if (NUMBER.test(t)) return Number(t.replace(/,/g, ''));
    if (TEXT_FIELDS.has(name)) {
      const k = textKey(t);
      return NAME_FIELDS.has(name) ? k.replace(ARTICLE, '') : k;
    }
    return t.replace(/\s+/g, ' ');
  }
  if (Array.isArray(value)) {
    const items = value.map((v) => normalForm(name, v, places));
    return SET_FIELDS.has(name)
      ? items
          .map((v) => [key(v), v])
          .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
          .map(([, v]) => v)
      : items;
  }
  if (value && typeof value === 'object') {
    const point = isPoint(value) && places !== undefined;
    return Object.fromEntries(
      Object.entries(value).map(([k, v]) => [
        k,
        point && (k === 'x' || k === 'y') ? Number(v.toFixed(places)) : normalForm(k, v, places),
      ]),
    );
  }
  return value;
}

/**
 * Groups the values of one field from several sources: { kinds: [normal kind per value], keys: [comparison key per
 * value] }. Points are rounded to the fewest decimals any value with points is written with, so a source that gives
 * 41.8 agrees with one that gives 41.84 and not with one that gives 41.9.
 */
export function compareKeys(field, values) {
  const precisions = values.map(precisionOf).filter((p) => p !== undefined);
  const places = precisions.length > 1 ? Math.min(...precisions) : undefined;
  const forms = values.map((v) => normalForm(field, v, places));
  return { kinds: forms.map(kindOf), keys: forms.map(key) };
}

/** True when two values of `field` differ only in formatting (or not at all). */
export function sameValue(field, a, b) {
  const { keys } = compareKeys(field, [a, b]);
  return keys[0] === keys[1];
}
