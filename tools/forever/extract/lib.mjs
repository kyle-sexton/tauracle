import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { inflateRawSync, inflateSync } from "node:zlib";

import { byCodeUnit } from "../../order.mjs";
import { writeAtomic } from "../../web.mjs";
import { canonical, sha256, typed } from "../lib/jsonl.mjs";

const plain = (value) => JSON.parse(JSON.stringify(value));

export const spotOf = (uiMapId, x, y) => ({
  uiMapId,
  x: Math.round(x * 10000) / 100,
  y: Math.round(y * 10000) / 100,
});

export function extraRecords() {
  const byId = new Map();
  return {
    at: (id) => (byId.get(id) ?? byId.set(id, { id, fields: { extra: {} } }).get(id)).fields,
    records: () => [...byId.values()],
  };
}

export function contractLines(source, type, records) {
  const sorted = [...records].sort((a, b) => a.id - b.id);
  for (let i = 0; i < sorted.length; i += 1) {
    if (!Number.isInteger(sorted[i].id))
      throw typed(
        "BAD_RECORD",
        `${source} ${type}: id ${JSON.stringify(sorted[i].id)} is not an integer`,
      );
    if (i && sorted[i].id === sorted[i - 1].id)
      throw typed("DUPLICATE_ID", `${source} ${type}: id ${sorted[i].id} given twice`);
  }
  return sorted
    .map((r) => {
      const fields = plain(r.fields);
      return `${JSON.stringify({ id: r.id, type, source, fields, hash: sha256(canonical(fields)) })}\n`;
    })
    .join("");
}

export function writeSource(
  root,
  source,
  byType,
  { build = null, ranAt = new Date().toISOString() } = {},
) {
  const dir = join(root, "out", source);
  const manifest = { source, build, ranAt, types: {} };
  const counts = {};
  for (const type of Object.keys(byType).sort(byCodeUnit)) {
    const text = contractLines(source, type, byType[type]);
    writeAtomic(join(dir, `${type}.jsonl`), text);
    counts[type] = byType[type].length;
    manifest.types[type] = {
      expected: counts[type],
      collected: counts[type],
      missing: [],
      missingCount: 0,
      failed: [],
      hash: sha256(text),
    };
  }
  writeAtomic(join(dir, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`);
  return counts;
}

const CONTINENT_INSTANCE = { 1414: 1, 1415: 0 };
const SIDE_FLAG = { A: 1, H: 2 };

export function taxiNodes(out) {
  const path = join(out, "out", "db2", "taxi.jsonl");
  if (!existsSync(path))
    throw typed("NO_TAXI", `no taxi nodes at ${path}: run node tools/forever/db2.mjs first`);
  const rows = readFileSync(path, "utf8")
    .split("\n")
    .filter(Boolean)
    .map((l) => JSON.parse(l))
    .filter((r) => r.fields.extra?.paths?.length);
  const key = (instance, name) => `${instance}:${name.split(",")[0].trim().toLowerCase()}`;
  return Object.fromEntries(
    Object.entries(SIDE_FLAG).map(([side, flag]) => {
      const byName = new Map(
        rows
          .filter((r) => r.fields.extra.flags & flag)
          .map((r) => [key(r.fields.extra.mapId, r.fields.name), r.id]),
      );
      return [side, (uiMapId, name) => byName.get(key(CONTINENT_INSTANCE[uiMapId], name)) ?? null];
    }),
  );
}

function decodeHalf(h) {
  const exp = (h >> 10) & 0x1f;
  const mant = h & 0x3ff;
  const v =
    exp === 0
      ? mant * 2 ** -24
      : exp === 31
        ? mant
          ? Number.NaN
          : Number.POSITIVE_INFINITY
        : (mant + 1024) * 2 ** (exp - 25);
  return h & 0x8000 ? -v : v;
}

function readCborNeed(buf, state, n) {
  if (state.at + n > buf.length)
    throw typed("BAD_CBOR", `CBOR ends at ${buf.length}, needs ${state.at + n}`);
}

function readCborLength(buf, state, info) {
  if (info < 24) return info;
  const size = { 24: 1, 25: 2, 26: 4, 27: 8 }[info];
  if (!size) throw typed("BAD_CBOR", `CBOR length code ${info} at ${state.at}`);
  readCborNeed(buf, state, size);
  const n = size === 8 ? Number(buf.readBigUInt64BE(state.at)) : buf.readUIntBE(state.at, size);
  state.at += size;
  return n;
}

function readCborSimple(buf, state, info) {
  if (info === 20) return false;
  if (info === 21) return true;
  if (info === 22 || info === 23) return null;
  const size = { 25: 2, 26: 4, 27: 8 }[info];
  if (!size) throw typed("BAD_CBOR", `CBOR simple value ${info} at ${state.at - 1}`);
  readCborNeed(buf, state, size);
  const v =
    size === 2
      ? decodeHalf(buf.readUInt16BE(state.at))
      : size === 4
        ? buf.readFloatBE(state.at)
        : buf.readDoubleBE(state.at);
  state.at += size;
  return v;
}

function readCborItem(buf, state) {
  readCborNeed(buf, state, 1);
  const head = buf[state.at];
  state.at += 1;
  const major = head >> 5;
  const info = head & 0x1f;
  if (major === 7) return readCborSimple(buf, state, info);
  if (info === 31) throw typed("BAD_CBOR", `CBOR indefinite length at ${state.at - 1}`);
  const n = readCborLength(buf, state, info);
  if (major === 0) return n;
  if (major === 1) return -1 - n;
  if (major === 2 || major === 3) {
    readCborNeed(buf, state, n);
    const text = buf.toString("utf8", state.at, state.at + n);
    state.at += n;
    return text;
  }
  if (major === 4) return Array.from({ length: n }, () => readCborItem(buf, state));
  if (major === 5) {
    const out = {};
    for (let i = 0; i < n; i += 1) {
      const key = readCborItem(buf, state);
      out[String(key)] = readCborItem(buf, state);
    }
    return out;
  }
  return readCborItem(buf, state);
}

export function decodeCbor(bytes) {
  const buf = Buffer.from(bytes);
  const state = { at: 0 };
  const value = readCborItem(buf, state);
  if (state.at !== buf.length)
    throw typed("BAD_CBOR", `CBOR has ${buf.length - state.at} bytes after its value`);
  return value;
}

export function luaList(value) {
  if (Array.isArray(value)) return value;
  if (!value || typeof value !== "object") return [];
  return Object.keys(value)
    .filter((k) => /^\d+$/.test(k))
    .sort((a, b) => a - b)
    .map((k) => value[k]);
}

export function tocMetadata(toc) {
  const map = new Map();
  for (const m of toc.matchAll(/^## ([^:\r\n]+):[ \t]*([^\r\n]*)$/gm)) map.set(m[1], m[2]);
  return map;
}

export const tocVersion = (path) =>
  existsSync(path) ? (/^## Version:\s*(\S+)/m.exec(readFileSync(path, "utf8"))?.[1] ?? null) : null;

export function storedValue(meta, key) {
  const value = meta.get(key);
  const parts = /^~(\d+)~$/.exec(value ?? "");
  if (!parts) return value;
  return Array.from({ length: Number(parts[1]) }, (_, i) => {
    const part = meta.get(`${key}-${i + 1}`);
    if (part === undefined)
      throw typed("BAD_CHUNK", `${key} declares ${parts[1]} parts but part ${i + 1} is missing`);
    return part;
  }).join("");
}

export function decodeCompressed(base64) {
  const bytes = Buffer.from(base64, "base64");
  let raw;
  try {
    raw = inflateSync(bytes);
  } catch {
    raw = inflateRawSync(bytes);
  }
  return decodeCbor(raw);
}
