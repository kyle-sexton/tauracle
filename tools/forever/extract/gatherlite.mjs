import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readGatherNodes, readGatherObjects } from '../../vendor.mjs';
import { luaList, spotOf } from './lib.mjs';

export const SOURCE = 'gatherlite';

/**
 * GatherLite's gatherable objects ({ <objectId>: { kind, label, minSkill?, levels? } }) and Forever node positions
 * ({ <objectId>: { <uiMapId>: [x1, y1, ...] } } in 0-1 units) as object records: name (the English label), spawns,
 * extra.gather { kind, minSkill, levels }. A node with no object entry keeps its spawns only.
 */
export function objectRecords(objects, nodes) {
  const byId = new Map();
  for (const [id, o] of Object.entries(objects ?? {})) {
    if (!/^\d+$/.test(id)) continue;
    byId.set(Number(id), {
      id: Number(id),
      fields: {
        name: o.label ?? o.name,
        extra: { gather: { kind: o.kind, minSkill: o.minSkill, levels: o.levels } },
      },
    });
  }
  for (const [id, maps] of Object.entries(nodes ?? {})) {
    if (!/^\d+$/.test(id)) continue;
    const spawns = [];
    for (const [uiMapId, flat] of Object.entries(maps ?? {})) {
      const xy = luaList(flat);
      for (let i = 0; i + 1 < xy.length; i += 2)
        spawns.push(spotOf(Number(uiMapId), xy[i], xy[i + 1]));
    }
    if (!spawns.length) continue;
    const r = byId.get(Number(id)) ?? { id: Number(id), fields: {} };
    r.fields.spawns = spawns;
    byId.set(r.id, r);
  }
  return [...byId.values()];
}

/** { build, byType } for GatherLite under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'GatherLite');
  if (!existsSync(join(root, 'scripts', 'nodes.lua'))) return { build: null, byType: {} };
  const toc = join(root, 'GatherLite.toc');
  const build = existsSync(toc)
    ? (/^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null)
    : null;
  const nodes = existsSync(join(root, 'plugins', 'database', 'data', 'forever.lua'))
    ? await readGatherNodes(root)
    : {};
  return { build, byType: { object: objectRecords(await readGatherObjects(root), nodes) } };
}
