import { canonical } from "./lib/jsonl.mjs";

const TEXT_FIELDS = new Set([
  "name",
  "title",
  "text",
  "description",
  "lines",
  "effects",
  "uiMapName",
]);
const NAME_FIELDS = new Set(["name", "title", "text", "uiMapName"]);
const MONEY_FIELDS = new Set(["sellPrice", "buyPrice", "price", "cost"]);
const SET_FIELDS = new Set([
  "zoneIds",
  "spawns",
  "sells",
  "loot",
  "contains",
  "sources",
  "objectives",
  "starts",
  "ends",
  "flags",
  "spells",
  "stock",
  "otherSources",
  "pickpocketing",
  "skinning",
  "mining",
  "herbalism",
  "engineering",
  "fishing",
  "cappedViews",
  "envChangeLabels",
]);

const kindOf = (v) => (v === null ? "null" : Array.isArray(v) ? "array" : typeof v);
const leaf = (field) => field.slice(field.lastIndexOf(".") + 1);

export const textKey = (s) =>
  String(s ?? "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
const ARTICLE = /^(?:the|a|an) (?=\S)/;

const NUMBER = /^[+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?$/;
const MONEY = /^(?:(\d+)\s*g(?:old)?)?\s*(?:(\d+)\s*s(?:ilver)?)?\s*(?:(\d+)\s*c(?:opper)?)?$/i;

export function copper(s) {
  const t = String(s).trim();
  const m = MONEY.exec(t);
  if (!t || !m || (m[1] === undefined && m[2] === undefined && m[3] === undefined))
    return undefined;
  return Number(m[1] ?? 0) * 10000 + Number(m[2] ?? 0) * 100 + Number(m[3] ?? 0);
}

const isPoint = (v) =>
  v &&
  typeof v === "object" &&
  !Array.isArray(v) &&
  typeof v.x === "number" &&
  typeof v.y === "number";
const decimals = (n) => {
  const s = String(n);
  const e = /e-(\d+)$/.exec(s);
  if (e) return Number(e[1]);
  const dot = s.indexOf(".");
  return dot < 0 ? 0 : s.length - dot - 1;
};

function precisionOf(value) {
  if (isPoint(value)) return Math.max(decimals(value.x), decimals(value.y));
  if (value && typeof value === "object") {
    const all = Object.values(value)
      .map(precisionOf)
      .filter((p) => p !== undefined);
    return all.length ? Math.max(...all) : undefined;
  }
  return undefined;
}

function normalString(name, value) {
  const t = value.trim();
  if (MONEY_FIELDS.has(name)) {
    const c = copper(t);
    if (c !== undefined) return c;
  }
  if (NUMBER.test(t)) return Number(t.replace(/,/g, ""));
  if (TEXT_FIELDS.has(name)) {
    const k = textKey(t);
    return NAME_FIELDS.has(name) ? k.replace(ARTICLE, "") : k;
  }
  return t.replace(/\s+/g, " ");
}

function normalArray(name, value, places) {
  const items = value.map((v) => normalForm(name, v, places));
  if (!SET_FIELDS.has(name)) return items;
  return items
    .map((v) => [canonical(v), v])
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([, v]) => v);
}

function normalForm(field, value, places) {
  const name = leaf(field);
  if (typeof value === "string") return normalString(name, value);
  if (Array.isArray(value)) return normalArray(name, value, places);
  if (value && typeof value === "object") {
    const point = isPoint(value) && places !== undefined;
    return Object.fromEntries(
      Object.entries(value).map(([k, v]) => [
        k,
        point && (k === "x" || k === "y") ? Number(v.toFixed(places)) : normalForm(k, v, places),
      ]),
    );
  }
  return value;
}

export function compareKeys(field, values) {
  const precisions =
    values.length > 1 ? values.map(precisionOf).filter((p) => p !== undefined) : [];
  const places = precisions.length > 1 ? Math.min(...precisions) : undefined;
  const forms = values.map((v) => normalForm(field, v, places));
  return { kinds: forms.map(kindOf), keys: forms.map(canonical) };
}

export function sameValue(field, a, b) {
  const { keys } = compareKeys(field, [a, b]);
  return keys[0] === keys[1];
}
