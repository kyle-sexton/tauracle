import { defaultFrames } from '../tools/route-audit.mjs';

/**
 * The client's own map frames for the Lua harnesses: { maps: uiMapId -> [width, height, left, top, instance], names:
 * uiMapId -> name }, yards as C_Map gives them, or null when tools/forever/db2.mjs has fetched no map tables.
 */
export function clientMaps() {
  const frames = defaultFrames();
  if (!frames) return null;
  const maps = {};
  const names = {};
  for (const id of frames.ids()) {
    names[id] = frames.map(id).name;
    const size = frames.size(id);
    const corner = frames.toWorld(id, 0, 0);
    if (size && corner) maps[id] = [size.width, size.height, corner.x, corner.y, corner.inst];
  }
  return { maps, names };
}

export const MISSING_MAPS = defaultFrames()
  ? []
  : ['the client map tables (node tools/forever/db2.mjs)'];
