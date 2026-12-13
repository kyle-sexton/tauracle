import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { taxiNodes, tocMetadata } from './lib.mjs';

export const SOURCE = 'leatrix';

const CONTINENT = /^\s*\[(\d+)\]\s*=\s*\{/;
const ROUTE = /^\s*\["([\d.:]+)"\]\s*=\s*(\d+(?:\.\d+)?),\s*--\s*(.+?)\s*$/;

/**
 * One side's flight file as rows { from, to, seconds, via }: each route is keyed by its stops' places on the taxi map
 * and names them in its comment, start first. `nodeOf(uiMapId, name)` is a stop's taxi node id. A flight with several
 * routes keeps the first, the one the file lists as usual; a route with a stop nodeOf does not know is in `skipped`.
 */
export function flightRoutes(text, nodeOf) {
  const rows = new Map();
  const skipped = [];
  let uiMapId = null;
  for (const line of text.split(/\r?\n/)) {
    const continent = CONTINENT.exec(line);
    if (continent) uiMapId = Number(continent[1]);
    const route = ROUTE.exec(line);
    if (!route) continue;
    const names = route[3].replace(/\(.*$/, '').split(',').map((s) => s.trim()).filter((n, i, all) => n && n !== all[i - 1]);
    const ids = names.map((n) => nodeOf(uiMapId, n));
    if (ids.length < 2 || ids.length * 2 > route[1].split(':').length || ids.some((id) => id === null)) {
      skipped.push(route[3]);
      continue;
    }
    const key = `${ids[0]}>${ids.at(-1)}`;
    if (!rows.has(key)) rows.set(key, { from: ids[0], to: ids.at(-1), seconds: Number(route[2]), via: ids.slice(1, -1) });
  }
  return { rows: [...rows.values()], skipped };
}

/** Both sides' rows ({ <H | A>: rows }) as taxi records: extra.flightSeconds { <side>: { <toNodeId>: seconds } }. */
export function taxiRecords(bySide) {
  const byId = new Map();
  for (const [side, rows] of Object.entries(bySide)) {
    for (const { from, to, seconds } of rows) {
      const r = byId.get(from) ?? byId.set(from, { id: from, fields: { extra: { flightSeconds: {} } } }).get(from);
      (r.fields.extra.flightSeconds[side] ??= {})[to] = seconds;
    }
  }
  return [...byId.values()];
}

/** { build, byType } for the source addon's flight times under the AddOns folder; `out`: the collected sources, for the client's taxi nodes. */
export async function extract(addonsDir, { out } = {}) {
  const root = join(addonsDir, 'Leatrix_Plus');
  const files = { H: join(root, 'Leatrix_Plus_Flight_Horde.lua'), A: join(root, 'Leatrix_Plus_Flight_Alliance.lua') };
  if (!Object.values(files).every((f) => existsSync(f))) return { build: null, byType: {} };
  const nodes = taxiNodes(out);
  const bySide = Object.fromEntries(Object.entries(files).map(([side, file]) => [side, flightRoutes(readFileSync(file, 'utf8'), nodes[side]).rows]));
  if (!Object.values(bySide).every((rows) => rows.length)) throw new Error('Leatrix_Plus flight files hold no route this reads; update tools/forever/extract/leatrix.mjs');
  const toc = join(root, 'Leatrix_Plus.toc');
  return { build: existsSync(toc) ? tocMetadata(readFileSync(toc, 'utf8')).get('Version')?.trim() ?? null : null, byType: { taxi: taxiRecords(bySide) } };
}
