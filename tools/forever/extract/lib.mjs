import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { inflateRawSync, inflateSync } from 'node:zlib';
import { writeAtomic } from '../../web.mjs';
import { canonical, sha256, typed } from '../lib/jsonl.mjs';

/** A JSON-safe copy of `value`: undefined members dropped, as a store record holds no undefined. */
export const plain = (value) => JSON.parse(JSON.stringify(value));

/** A map spot { uiMapId, x, y } in 0-100 map percent, 2 decimals, from 0-1 units. */
export const spotOf = (uiMapId, x, y) => ({
  uiMapId,
  x: Math.round(x * 10000) / 100,
  y: Math.round(y * 10000) / 100,
});

/** Records made on first use: at(id) is a record's fields, { extra: {} } when new; records() lists them in the order made. */
export function extraRecords() {
  const byId = new Map();
  return {
    at: (id) => (byId.get(id) ?? byId.set(id, { id, fields: { extra: {} } }).get(id)).fields,
    records: () => [...byId.values()],
  };
}

/**
 * One source's records as contract lines (tools/forever/normalize.mjs reads them): { id, type, source, fields, hash }
 * per record, sorted by id, `hash` the sha256 of the record's canonical fields. Throws DUPLICATE_ID on an id given twice.
 */
export function contractLines(source, type, records) {
  const sorted = [...records].sort((a, b) => a.id - b.id);
  for (let i = 0; i < sorted.length; i += 1) {
    if (!Number.isInteger(sorted[i].id))
      throw typed(
        'BAD_RECORD',
        `${source} ${type}: id ${JSON.stringify(sorted[i].id)} is not an integer`,
      );
    if (i && sorted[i].id === sorted[i - 1].id)
      throw typed('DUPLICATE_ID', `${source} ${type}: id ${sorted[i].id} given twice`);
  }
  return sorted
    .map((r) => {
      const fields = plain(r.fields);
      return `${JSON.stringify({ id: r.id, type, source, fields, hash: sha256(canonical(fields)) })}\n`;
    })
    .join('');
}

/**
 * Writes <root>/out/<source>/<type>.jsonl for each type of `byType` ({ <type>: records }) and the source's
 * manifest.json ({ source, build, ranAt, types: { <type>: { expected, collected, missing, missingCount, failed, hash } } }).
 * Returns { <type>: record count }.
 */
export function writeSource(
  root,
  source,
  byType,
  { build = null, ranAt = new Date().toISOString() } = {},
) {
  const dir = join(root, 'out', source);
  const manifest = { source, build, ranAt, types: {} };
  const counts = {};
  for (const type of Object.keys(byType).sort()) {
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
  writeAtomic(join(dir, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`);
  return counts;
}

const CONTINENT_INSTANCE = { 1414: 1, 1415: 0 };
const SIDE_FLAG = { A: 1, H: 2 };

/**
 * Each side's (continent uiMapId, short name) -> taxi node id or null, from the client's TaxiNodes the db2 step wrote
 * under <out>/out/db2: the nodes of the side's network, "Crossroads" for "Crossroads, The Barrens". Throws NO_TAXI
 * without them.
 */
export function taxiNodes(out) {
  const path = join(out, 'out', 'db2', 'taxi.jsonl');
  if (!existsSync(path))
    throw typed('NO_TAXI', `no taxi nodes at ${path}: run node tools/forever/db2.mjs first`);
  const rows = readFileSync(path, 'utf8')
    .split('\n')
    .filter(Boolean)
    .map((l) => JSON.parse(l))
    .filter((r) => r.fields.extra?.paths?.length);
  const key = (instance, name) => `${instance}:${name.split(',')[0].trim().toLowerCase()}`;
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

/**
 * RFC 8949 CBOR bytes -> a JS value: maps become objects keyed by the key's string form, byte strings are read as UTF-8
 * text (QuestieDB stores its Lua strings that way), tags are dropped. Throws BAD_CBOR on malformed input.
 */
export function decodeCbor(bytes) {
  const buf = Buffer.from(bytes);
  let at = 0;
  const need = (n) => {
    if (at + n > buf.length) throw typed('BAD_CBOR', `CBOR ends at ${buf.length}, needs ${at + n}`);
  };
  const length = (info) => {
    if (info < 24) return info;
    const size = { 24: 1, 25: 2, 26: 4, 27: 8 }[info];
    if (!size) throw typed('BAD_CBOR', `CBOR length code ${info} at ${at}`);
    need(size);
    const n = size === 8 ? Number(buf.readBigUInt64BE(at)) : buf.readUIntBE(at, size);
    at += size;
    return n;
  };
  const half = (h) => {
    const exp = (h >> 10) & 0x1f;
    const mant = h & 0x3ff;
    const v =
      exp === 0
        ? mant * 2 ** -24
        : exp === 31
          ? mant
            ? NaN
            : Infinity
          : (mant + 1024) * 2 ** (exp - 25);
    return h & 0x8000 ? -v : v;
  };
  const item = () => {
    need(1);
    const head = buf[at];
    at += 1;
    const major = head >> 5;
    const info = head & 0x1f;
    if (major === 7) {
      if (info === 20) return false;
      if (info === 21) return true;
      if (info === 22 || info === 23) return null;
      const size = { 25: 2, 26: 4, 27: 8 }[info];
      if (!size) throw typed('BAD_CBOR', `CBOR simple value ${info} at ${at - 1}`);
      need(size);
      const v =
        size === 2
          ? half(buf.readUInt16BE(at))
          : size === 4
            ? buf.readFloatBE(at)
            : buf.readDoubleBE(at);
      at += size;
      return v;
    }
    if (info === 31) throw typed('BAD_CBOR', `CBOR indefinite length at ${at - 1}`);
    const n = length(info);
    if (major === 0) return n;
    if (major === 1) return -1 - n;
    if (major === 2 || major === 3) {
      need(n);
      const text = buf.toString('utf8', at, at + n);
      at += n;
      return text;
    }
    if (major === 4) return Array.from({ length: n }, item);
    if (major === 5) {
      const out = {};
      for (let i = 0; i < n; i += 1) {
        const key = item();
        out[String(key)] = item();
      }
      return out;
    }
    return item();
  };
  const value = item();
  if (at !== buf.length)
    throw typed('BAD_CBOR', `CBOR has ${buf.length - at} bytes after its value`);
  return value;
}

/** A Lua table read from CBOR (an array, or an object keyed "1".."n") as a JS array; anything else as []. */
export function luaList(value) {
  if (Array.isArray(value)) return value;
  if (!value || typeof value !== 'object') return [];
  return Object.keys(value)
    .filter((k) => /^\d+$/.test(k))
    .sort((a, b) => a - b)
    .map((k) => value[k]);
}

/** Every `## <key>: <value>` line of a TOC, as a Map. */
export function tocMetadata(toc) {
  const map = new Map();
  for (const m of toc.matchAll(/^## ([^:\r\n]+):[ \t]*([^\r\n]*)$/gm)) map.set(m[1], m[2]);
  return map;
}

/** The first word of a TOC file's `## Version:` line, or null without the file or the line. */
export const tocVersion = (path) =>
  existsSync(path) ? (/^## Version:\s*(\S+)/m.exec(readFileSync(path, 'utf8'))?.[1] ?? null) : null;

/** A TOC metadata value, its `~N~` chunk header resolved to the joined `<key>-1`..`<key>-N` parts, or undefined. */
export function storedValue(meta, key) {
  const value = meta.get(key);
  const parts = /^~(\d+)~$/.exec(value ?? '');
  if (!parts) return value;
  return Array.from({ length: Number(parts[1]) }, (_, i) => {
    const part = meta.get(`${key}-${i + 1}`);
    if (part === undefined)
      throw typed('BAD_CHUNK', `${key} declares ${parts[1]} parts but part ${i + 1} is missing`);
    return part;
  }).join('');
}

/** A compressed base64 CBOR value (QuestieDB's id header) decoded; the compression is tried as zlib, then raw deflate. */
export function decodeCompressed(base64) {
  const bytes = Buffer.from(base64, 'base64');
  let raw;
  try {
    raw = inflateSync(bytes);
  } catch {
    raw = inflateRawSync(bytes);
  }
  return decodeCbor(raw);
}
