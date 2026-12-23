import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { typed } from '../lib/jsonl.mjs';

export const SOURCE = 'client-cache';

const HEADER = 24;

/** The records of a client cache file (.wdb): its build and [{ id, data }]. A file of another kind than `signature` throws BAD_WDB. */
export function wdbRecords(bytes, signature) {
  const found = bytes.length >= HEADER ? bytes.toString('latin1', 0, 4) : '';
  if (found !== signature)
    throw typed(
      'BAD_WDB',
      `client cache starts with ${JSON.stringify(found)}, expected ${signature}`,
    );
  const records = [];
  for (let at = HEADER; at + 8 <= bytes.length; ) {
    const id = bytes.readUInt32LE(at);
    const size = bytes.readUInt32LE(at + 4);
    if (!id || at + 8 + size > bytes.length) break;
    records.push({ id, data: bytes.subarray(at + 8, at + 8 + size) });
    at += 8 + size;
  }
  return { build: bytes.readUInt32LE(4), records };
}

/** The first text of two or more characters in `data` from `at` that ends in a zero byte. */
export function textAt(data, at) {
  for (let start = at; start < data.length; start += 1) {
    if (data[start] < 0x20) continue;
    let end = start;
    while (end < data.length && data[end] >= 0x20) end += 1;
    if (data[end] === 0 && end - start > 1) {
      const text = data.toString('utf8', start, end);
      if (!text.includes('�')) return text;
    }
    start = end;
  }
  return undefined;
}

/** What the server told this client of a quest: its level and the level it needs. */
export const questFields = (data) => ({
  level: data.readInt32LE(8),
  minLevel: data.readInt32LE(16),
});
const KINDS = Object.freeze({
  quest: { file: 'questcache.wdb', signature: 'TSQW', fields: questFields },
  npc: {
    file: 'creaturecache.wdb',
    signature: 'BOMW',
    fields: (data) => ({ name: textAt(data, 14) }),
  },
  object: {
    file: 'gameobjectcache.wdb',
    signature: 'BOGW',
    fields: (data) => ({ name: textAt(data, 8) }),
  },
});

/** { build, byType } of the server's answers the game client keeps on disk (enUS); a missing file adds nothing. */
export async function extract(addonsDir) {
  const dir = join(addonsDir, '..', '..', 'Cache', 'WDB', 'enUS');
  const byType = {};
  let build = null;
  for (const [type, { file, signature, fields }] of Object.entries(KINDS)) {
    if (!existsSync(join(dir, file))) continue;
    const cache = wdbRecords(readFileSync(join(dir, file)), signature);
    build = String(Math.max(Number(build ?? 0), cache.build));
    byType[type] = cache.records
      .map(({ id, data }) => ({ id, fields: fields(data) }))
      .sort((a, b) => a.id - b.id);
  }
  return { build, byType };
}
