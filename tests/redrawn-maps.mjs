import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { redrawnMaps } from '../tools/forever/frames.mjs';
import { uiMapFrames } from '../tools/forever/maps.mjs';
import { slug } from '../tools/web.mjs';

/** The Forever client's rows of the four zones it redrew and of two it did not. */
export const UI =
  'ID,Name_lang,ParentUiMapID,Type\n1411,Durotar,1414,3\n1412,Mulgore,1414,3\n1423,Eastern Plaguelands,1415,3\n1433,Redridge Mountains,1415,3\n1453,Stormwind City,1415,3\n2548,Riverglades,1415,3\n';
export const ASSIGNMENT = `UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5,ID,UiMapID,MapID
0,0,1,1,-1716.667,-7250,0,1808.333,-1962.5,0,1,1411,1
0,0,1,1,-3835.416,-3675,0,266.666,2479.167,0,2,1412,1
0,0,1,1,825,-6558.334,0,3691.667,-2256.25,0,3,1423,0
0,0,1,1,-10022.916,-3852.084,0,-8575,-1681.25,0,4,1433,0
0,0,1,1,-9154.17,-14.584,0,-7995.83,1722.92,0,5,1453,0
0,0,1,1,-9000,-5000,0,-7000,-2000,0,6,2548,0
`;

export const redrawn = (places) => redrawnMaps(uiMapFrames(UI, ASSIGNMENT), places);
export const at = (x, y, uiMapId = 1423) => ({ uiMapId, x, y });
/** 'x,y x,y' as map points. */
export const pts = (text, uiMapId = 1423) =>
  text.split(' ').map((p) => at(...p.split(',').map(Number), uiMapId));

export function put(path, body) {
  mkdirSync(join(path, '..'), { recursive: true });
  writeFileSync(path, body);
}

/** A page's body in the raw web cache. */
export function putPage(rawCacheRoot, url, body) {
  const { host, name } = slug(url, 'html');
  put(join(rawCacheRoot, host, name), `fetchedAt: 2026-12-05T09:11:56.205Z\n\n${body}`);
}

/** The client's map tables as tools/forever/db2.mjs leaves them under `root`. */
export function putMapTables(root, rawCacheRoot) {
  const url = (table) => `https://tables.test/${table}`;
  putPage(rawCacheRoot, url('UiMap'), UI);
  putPage(rawCacheRoot, url('UiMapAssignment'), ASSIGNMENT);
  put(
    join(root, 'out', 'db2', 'manifest.json'),
    JSON.stringify({
      tables: { UiMap: { url: url('UiMap') }, UiMapAssignment: { url: url('UiMapAssignment') } },
    }),
  );
}
