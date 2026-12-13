import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { nodesInForever } from '../tools/data/world.mjs';
import { dangersToForever, redrawnMaps, withoutEraCopies } from '../tools/forever/frames.mjs';
import { loadUiMapFrames, uiMapFrames } from '../tools/forever/maps.mjs';
import { mergeEntity } from '../tools/forever/normalize.mjs';
import { liveOptions } from '../tools/web.mjs';
import { repoRoot } from '../tools/config.mjs';

const UI = 'ID,Name_lang,ParentUiMapID,Type\n1411,Durotar,1414,3\n1412,Mulgore,1414,3\n1423,Eastern Plaguelands,1415,3\n1433,Redridge Mountains,1415,3\n1453,Stormwind City,1415,3\n2548,Riverglades,1415,3\n';
const ASSIGNMENT = `UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5,ID,UiMapID,MapID
0,0,1,1,-1716.667,-7250,0,1808.333,-1962.5,0,1,1411,1
0,0,1,1,-3835.416,-3675,0,266.666,2479.167,0,2,1412,1
0,0,1,1,825,-6558.334,0,3691.667,-2256.25,0,3,1423,0
0,0,1,1,-10022.916,-3852.084,0,-8575,-1681.25,0,4,1433,0
0,0,1,1,-9154.17,-14.584,0,-7995.83,1722.92,0,5,1453,0
0,0,1,1,-9000,-5000,0,-7000,-2000,0,6,2548,0
`;
const maps = redrawnMaps(uiMapFrames(UI, ASSIGNMENT));
const at = (x, y, uiMapId = 1423) => ({ uiMapId, x, y });

test('the zones Forever redrew are those whose box differs from the Classic Era client\'s', () => {
  assert.deepEqual([...maps.keys()], [1412, 1423, 1433, 1453]);
  assert.deepEqual(redrawnMaps(null), new Map());
});

test('the installed client redraws exactly the four zones', { skip: !existsSync(join(repoRoot, 'data', 'forever', 'out', 'db2', 'manifest.json')) }, () => {
  const frames = loadUiMapFrames({ db2Dir: join(repoRoot, 'data', 'forever', 'out', 'db2'), rawCacheRoot: liveOptions().rawCacheRoot });
  assert.deepEqual([...redrawnMaps(frames).keys()], [1412, 1423, 1433, 1453]);
});

test('a page\'s Light\'s Hope points on the old map go where the page holds the new one too, and are shifted where it does not (NPCs 11035, 11036, 16116)', () => {
  assert.deepEqual(withoutEraCopies([at(81.4, 58.2), at(81.6, 58.2)], [at(71.7, 48.69)], maps), [at(71.59, 48.63), at(71.77, 48.63)]);
  assert.deepEqual(withoutEraCopies([at(71.6, 49.8), at(81.4, 59.4), at(81.4, 59.6)], [at(71.74, 50.01)], maps), [at(71.6, 49.8)]);
  assert.deepEqual(withoutEraCopies([at(71.8, 48.4), at(81.6, 57.8)], [], maps), [at(71.8, 48.4)]);
});

test('a place nothing else backs, a place on a map nothing redrew, and a place that moved in Forever all stand', () => {
  assert.deepEqual(withoutEraCopies([at(81.4, 58.2)], [], maps), [at(81.4, 58.2)]);
  assert.deepEqual(withoutEraCopies([at(50, 50, 1411)], [at(40, 40, 1411)], maps), [at(50, 50, 1411)]);
  assert.deepEqual(withoutEraCopies([at(30, 30)], [at(71.7, 48.69)], maps), [at(30, 30)]);
});

test('of many spawns only those whose shifted place meets another source are dropped, not those that meet each other', () => {
  const herd = Array.from({ length: 12 }, (_, i) => at(20 + i * 5, 30));
  assert.deepEqual(withoutEraCopies(herd, [], maps), herd);
  assert.deepEqual(withoutEraCopies([...herd, at(81.4, 58.2)], [at(71.7, 48.69)], maps), herd);
});

test('a page cluster far from all the places other sources give goes, where they give plenty (NPC 547, Redridge)', () => {
  const clean = [[33.3, 73.29], [28.8, 71.26], [28.23, 65.78], [28.85, 61.07], [26.99, 71.09], [17.2, 49.1], [11.4, 48.2], [12.9, 46.1]].map(([x, y]) => at(x, y, 1433));
  const page = [at(33.6, 73.3, 1433), at(22.7, 59.3, 1433), at(49.9, 43.2, 1433)];
  const spawns = (known, uiMapId = 1433) => {
    const on = (list) => list.map((p) => ({ ...p, uiMapId }));
    return mergeEntity('npc', 547, { 'wowhead-page': { spawns: on(page) }, questie: { spawns: on(known) } }, undefined, null, maps).record.fields.spawns.length;
  };
  assert.equal(spawns(clean), 2);
  assert.equal(spawns(clean.slice(1)), 3, 'few places say little of where else it stands');
  assert.equal(spawns(clean, 1411), 3, 'a map nothing redrew');
});

test('the store holds the NPC on the new map when its page holds only the old one (NPC 16116)', () => {
  const npc = { 'wowhead-page': { spawns: [at(81.4, 58.2), at(81.6, 58.2)] }, foreverdb: { seenInForever: true, spawns: [at(71.7, 48.7)] }, questie: { spawns: [at(71.7, 48.69)] } };
  const { record } = mergeEntity('npc', 16116, npc, undefined, null, maps);
  assert.deepEqual(record.fields.spawns, [at(71.59, 48.63), at(71.77, 48.63)]);
  assert.deepEqual(mergeEntity('npc', 16116, { ...npc, 'wowhead-page': { spawns: [...npc['wowhead-page'].spawns, { x: 1, y: 1 }] } }, undefined, null, maps).record.fields.spawns[0], at(71.59, 48.63), 'a page point on no map changes nothing');
});

test('a page-only place and the gathering addon\'s old-frame nodes: the first stands, the second go', () => {
  assert.deepEqual(mergeEntity('npc', 1, { 'wowhead-page': { spawns: [at(81.4, 58.2)] } }, undefined, null, maps).record.fields.spawns, [at(81.4, 58.2)]);
  const node = { gatherlite: { spawns: [at(81.4, 59.4), at(10, 10)] }, questie: { spawns: [at(71.6, 49.8)] } };
  assert.deepEqual(mergeEntity('object', 2, node, undefined, null, maps).record.fields.spawns, [at(10, 10)]);
});

test('a danger list\'s mobs on an old map are put on the new one by their spawns, one already on it stays (Borelgore, Arra\'chea)', () => {
  const dangers = { Horde: { 1423: [{ name: 'Borelgore <Boss>', x: 0.545, y: 0.318, path: [[0.545, 0.318], [0.814, 0.594]] }, { name: 'Unknown', x: 0.5, y: 0.5 }],
    1412: [{ name: 'Arra\'chea', x: 0.506, y: 0.246 }], 1411: [{ name: 'Borelgore <Boss>', x: 0.1, y: 0.1 }] } };
  const spawns = { 'Borelgore <Boss>': [at(47.6, 25.1)], 'Arra\'chea': [at(50, 25, 1412)] };
  const placed = dangersToForever(dangers, (name) => spawns[name], maps).Horde;
  assert.deepEqual(placed[1423][0], { name: 'Borelgore <Boss>', x: 0.4739, y: 0.2485, path: [[0.4739, 0.2485], [0.7159, 0.4971]] });
  assert.deepEqual([placed[1423][1], placed[1412], placed[1411]], [dangers.Horde[1423][1], dangers.Horde[1412], dangers.Horde[1411]]);
});

test('a gather node on an old map goes where the store has the node on the new one', () => {
  const nodes = { 1731: { 1423: [0.814, 0.594, 0.2, 0.2], 1411: [0.5, 0.5] } };
  assert.deepEqual(nodesInForever(nodes, new Map([[1731, [at(71.6, 49.8)]]]), maps), { 1731: { 1423: [0.2, 0.2], 1411: [0.5, 0.5] } });
});
