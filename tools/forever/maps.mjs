import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { rawBody, slug } from '../web.mjs';
import { parseCsv } from './lib/csv.mjs';

/** The client's UiMap.Type values that span more than one zone: Cosmic, World, Continent. */
const WIDE_TYPES = new Set([0, 1, 2]);

/** The low-confidence reason of a position whose every source puts it on a wide map only. */
export const WIDE_ONLY = 'continent or world map only';

/**
 * The client's UiMap table (wago.tools db2 CSV) -> { type(uiMapId), wide(uiMapId), fingerprint }. A map the table lacks
 * (QuestieDB's legacy dungeon ids) has type undefined and is not wide; fingerprint changes with any id's type.
 */
export function uiMapTypes(csv) {
  const types = new Map();
  for (const { values } of parseCsv(csv).rows) {
    const id = Number(values.ID);
    const type = Number(values.Type);
    if (Number.isInteger(id) && values.Type !== '' && Number.isInteger(type)) types.set(id, type);
  }
  const fingerprint = [...types].sort(([a], [b]) => a - b).map(([id, type]) => `${id}:${type}`).join(',');
  return Object.freeze({ type: (id) => types.get(id), wide: (id) => WIDE_TYPES.has(types.get(id)), fingerprint });
}

/**
 * The map types of the UiMap table tools/forever/db2.mjs last fetched: its url from <db2Dir>/manifest.json, its body
 * from the raw web cache. Reads no network; null when the manifest or the cached CSV is missing.
 */
export function loadUiMapTypes({ db2Dir, rawCacheRoot }) {
  const manifestPath = join(db2Dir, 'manifest.json');
  if (!existsSync(manifestPath)) return null;
  const url = JSON.parse(readFileSync(manifestPath, 'utf8')).tables?.UiMap?.url;
  if (!url) return null;
  const { host, name } = slug(url, 'html');
  const path = join(rawCacheRoot, host, name);
  return existsSync(path) ? uiMapTypes(rawBody(readFileSync(path, 'utf8'))) : null;
}

const pointKey = (p) => `${p.uiMapId}:${p.x}:${p.y}`;

/**
 * One position field's candidates ({ <source>: value }) with wide-map points set aside, since a point on a continent
 * or world map is no zone position. A candidate holding zone points keeps only those; one with wide points only takes
 * the zone points of the candidates whose identity(value) equals its own (null: no identity, shared with none);
 * the sources that took them are in borrowed; with none to take it stays as given and its source is in wideOnly.
 * Returns { candidates, wideOnly: Set, borrowed: Set }.
 */
export function zonePositions(candidates, maps, { pointsOf, withPoints, identity = () => '' }) {
  const isZone = (p) => !maps.wide(p.uiMapId);
  const zoneBy = new Map();
  for (const value of Object.values(candidates)) {
    const id = identity(value);
    if (id === null) continue;
    const list = zoneBy.get(id) ?? new Map();
    for (const p of (pointsOf(value) ?? []).filter(isZone)) if (!list.has(pointKey(p))) list.set(pointKey(p), p);
    zoneBy.set(id, list);
  }
  const out = {};
  const wideOnly = new Set();
  const borrowed = new Set();
  for (const [source, value] of Object.entries(candidates)) {
    const points = pointsOf(value) ?? [];
    const own = points.filter(isZone);
    if (own.length === points.length) out[source] = value;
    else if (own.length) out[source] = withPoints(value, own);
    else {
      const id = identity(value);
      const shared = id === null ? [] : [...zoneBy.get(id).values()];
      if (shared.length) {
        out[source] = withPoints(value, shared);
        borrowed.add(source);
      } else {
        out[source] = value;
        wideOnly.add(source);
      }
    }
  }
  return { candidates: out, wideOnly, borrowed };
}
