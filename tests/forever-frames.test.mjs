import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { repoRoot } from "../tools/config.mjs";
import { nodesInForever } from "../tools/data/world.mjs";
import { dangersToForever, redrawnMaps, withoutEraCopies } from "../tools/forever/frames.mjs";
import { loadUiMapFrames } from "../tools/forever/maps.mjs";
import { mergeEntity } from "../tools/forever/normalize.mjs";
import { liveOptions } from "../tools/web.mjs";
import { at, pts, redrawn } from "./redrawn-maps.mjs";
import { skipIf } from "./skip-if.mjs";

const maps = redrawn();
const off = (p, places) => Math.min(...places.map((q) => Math.hypot(q.x - p.x, q.y - p.y)));

test("the zones Forever redrew are those whose box differs from the Classic Era client's", () => {
  assert.deepEqual([...maps.keys()], [1412, 1423, 1433, 1453]);
  assert.deepEqual(redrawnMaps(null), new Map());
});

test(
  "the installed client redraws exactly the four zones",
  skipIf(!existsSync(join(repoRoot, "data", "forever", "out", "db2", "manifest.json"))),
  () => {
    const frames = loadUiMapFrames({
      db2Dir: join(repoRoot, "data", "forever", "out", "db2"),
      rawCacheRoot: liveOptions().rawCacheRoot,
    });
    assert.deepEqual([...redrawnMaps(frames).keys()], [1412, 1423, 1433, 1453]);
  },
);

test("a page's Light's Hope points on the old map give way to the NPC's clean place, or to the page's own point on the new map (NPCs 11035, 11036, 16116)", () => {
  assert.deepEqual(withoutEraCopies([at(81.4, 58.2), at(81.6, 58.2)], [at(71.7, 48.69)], maps), [
    at(71.7, 48.69),
  ]);
  assert.deepEqual(
    withoutEraCopies([at(71.6, 49.8), at(81.4, 59.4), at(81.4, 59.6)], [at(71.74, 50.01)], maps),
    [at(71.6, 49.8), at(71.74, 50.01)],
  );
  assert.deepEqual(withoutEraCopies([at(71.8, 48.4), at(81.6, 57.8)], [], maps), [at(71.8, 48.4)]);
});

test("a place nothing else backs and a place on a map nothing redrew stand; one far from the clean place on either map gives way to it", () => {
  assert.deepEqual(withoutEraCopies([at(81.4, 58.2)], [], maps), [at(81.4, 58.2)]);
  assert.deepEqual(withoutEraCopies([at(50, 50, 1411)], [at(40, 40, 1411)], maps), [
    at(50, 50, 1411),
  ]);
  assert.deepEqual(withoutEraCopies([at(30, 30)], [at(71.7, 48.69)], maps), [at(71.7, 48.69)]);
});

test("many spawns of one thing that meet each other when shifted are a herd, not copies", () => {
  const herd = Array.from({ length: 12 }, (_, i) => at(20 + i * 5, 30));
  assert.deepEqual(withoutEraCopies(herd, [], maps), herd);
});

test("a page cluster far from the places other sources give gives way to them (NPC 547, Redridge)", () => {
  const clean = pts(
    "33.3,73.29 28.8,71.26 28.23,65.78 28.85,61.07 26.99,71.09 12.13,46.93 13.42,43.63 14.74,39.97",
    1433,
  );
  const page = pts("33.6,73.3 12.1,46.2 49.9,43.2", 1433);
  const spawns = (known, uiMapId = 1433) => {
    const on = (list) => list.map((p) => ({ ...p, uiMapId }));
    return mergeEntity(
      "npc",
      547,
      { "wowhead-page": { spawns: on(page) }, questie: { spawns: on(known) } },
      { redrawn: maps },
    ).record.fields.spawns;
  };
  assert.deepEqual(spawns(clean), [page[0], page[1], clean[3]]);
  assert.equal(spawns(clean, 1411).length, 3, "a map nothing redrew");
  assert.deepEqual(
    withoutEraCopies(page.slice(2), clean, redrawn(page.slice(2))),
    [clean[3]],
    "another thing's spot there says nothing of where this one stands",
  );
});

test("the store holds the NPC on the new map when its page holds only the old one (NPC 16116)", () => {
  const npc = {
    "wowhead-page": { spawns: [at(81.4, 58.2), at(81.6, 58.2)] },
    foreverdb: { seenInForever: true, spawns: [at(71.7, 48.7)] },
    questie: { spawns: [at(71.7, 48.69)] },
  };
  const { record } = mergeEntity("npc", 16116, npc, { redrawn: maps });
  assert.deepEqual(record.fields.spawns, [at(71.7, 48.69)]);
  assert.deepEqual(
    mergeEntity(
      "npc",
      16116,
      { ...npc, "wowhead-page": { spawns: [...npc["wowhead-page"].spawns, { x: 1, y: 1 }] } },
      { redrawn: maps },
    ).record.fields.spawns[0],
    at(71.7, 48.69),
    "a page point on no map changes nothing",
  );
});

const TERRORDALE = pts(
  "10.91,22.64 12.16,22.59 11.29,20.05 15.48,20.92 12.07,24.22 11.53,19.9 11.36,20.78 13.13,24.81 11.82,21.3 12,23.15 14.59,25.65 15.31,24.33 8.81,20.87 11.54,21.2 11.42,19.81 10.47,19.29 11.18,20.01 15.11,20.73 11.84,22.72 14.84,22.93 10.23,15.9 11.23,21.1 14.86,21.35 10.46,19.7 8.11,20.86 8.68,19.81 8.54,21.59 9.43,20.48 9.35,21.98 9.14,22.59 10.37,19.8 13.02,20.87 11.11,17.41 11.74,18.14 13.81,21.78",
);
const TERRORDALE_PAGE = pts(
  "12.1,26.5 13.8,32.2 14,21.6 14,24.4 14.1,25.6 14.3,25.1 14.4,31 14.4,33 14.6,31 14.9,28.7 15,34.2 15.4,31.6 15.4,33.4 15.9,29.9 16,25.2 16,29.4 16.4,30.8 16.6,30.8 16.8,26.2 16.9,26.5 17.2,34.2 17.4,28.2 17.6,30.2 17.8,27.2 17.8,31 18.2,28.6 18.2,32.4 18.2,32.6 18.4,36 18.6,36 19.6,32.2 19.6,36.8 20.4,33.2 20.6,33.4 20.6,33.6 21.4,37.6 21.6,34.4 21.6,34.6 21.8,32.8 22.2,36.2 22.4,32.2",
);

test("a herd whose page mixes both maps stays among its clean spawns (NPC 14564, quests 97176 and 7640)", () => {
  const spawns = withoutEraCopies(TERRORDALE_PAGE, TERRORDALE, maps);
  assert.ok(Math.max(...spawns.map((p) => off(p, TERRORDALE))) < 2, JSON.stringify(spawns));
  assert.ok(
    spawns.some((p) => p.x === 14 && p.y === 21.6),
    "a page point on the new map stays",
  );
});

test("a patrol's page points off its one clean place go to it (NPC 464, quests 129, 130 and 244)", () => {
  const clean = [at(10.37, 71.26, 1433), at(10.4, 71.4, 1433), at(10.41, 71.37, 1433)];
  const spawns = withoutEraCopies(
    pts("10.4,71.4 10.4,71.6 10.6,71.4 15.2,71.4 15.2,71.6 15.6,71.4 17.2,69.4 17.2,69.6", 1433),
    clean,
    maps,
  );
  assert.ok(
    Math.max(...spawns.map((p) => off(p, [at(10.4, 71.4, 1433)]))) < 0.3,
    JSON.stringify(spawns),
  );
});

test("a giver's walk on the new map keeps the points nothing settles by itself (NPC 272203, quest 98430)", () => {
  const clean = pts("33.12,65.92 33.1,65.9 33.12,65.96", 1412);
  const page = pts("33,65.8 33.3,63.3 33.7,63.1 33.9,63.6 34.6,65 36,64.7", 1412);
  const spots = pts("33.3,63.3 33.7,63.1 34.64,65.06", 1412);
  assert.ok(withoutEraCopies(page, clean, redrawn(spots)).includes(page[5]));
  assert.ok(
    !withoutEraCopies(page.slice(5), clean, redrawn(spots)).includes(page[5]),
    "alone nothing settles it",
  );
});

test("a giver whose page path crosses the zone stands by its clean place (NPC 228619, quest 84318)", () => {
  const clean = at(53.44, 58.53);
  const spawns = withoutEraCopies(
    pts("23.9,73.2 30.2,68.1 32.4,67.6 53.4,58.4 53.4,58.6 54.5,59.7 61.2,69.2"),
    [clean],
    maps,
  );
  assert.deepEqual(spawns, [clean, at(53.4, 58.4), at(53.4, 58.6), at(54.5, 59.7)]);
  assert.deepEqual(
    withoutEraCopies([at(32.4, 67.6)], [clean], redrawn([at(32.4, 67.6)])),
    [clean],
    "a ghoul standing there does not place him",
  );
});

test("spots of other things settle a point its own places do not, unless the two disagree", () => {
  const clean = [at(50, 50)];
  const point = at(57, 57);
  const shifted = at(49.64, 47.54);
  assert.deepEqual(
    withoutEraCopies([at(45, 45)], clean, maps),
    [at(45, 45)],
    "nearer as it stands",
  );
  assert.deepEqual(withoutEraCopies([at(44, 56)], clean, redrawn([at(44, 56)])), [at(44, 56)]);
  assert.deepEqual(withoutEraCopies([at(44, 56)], clean, maps), clean, "nothing settles it");
  assert.deepEqual(withoutEraCopies([point], clean, redrawn([shifted])), clean);
  assert.deepEqual(
    withoutEraCopies([point], clean, redrawn([point])),
    clean,
    "the spots and its own place disagree",
  );
  assert.deepEqual(
    withoutEraCopies([at(50.5, 50)], clean, redrawn([at(43.79, 41.24)])),
    [at(50.5, 50)],
    "its own place is there",
  );
});

test("a mob only a page places is read on the map most of its points meet other things on (NPC 16141)", () => {
  const page = pts("16.2,78 16.4,76.2 17,77.4 21.4,86 23.2,70.2");
  const onNew = redrawn(pts("16.2,78 16.45,76.2 17,77.35"));
  const onOld = redrawn(pts("12.93,66.45 13.11,64.83 13.65,65.91"));
  assert.deepEqual(withoutEraCopies(page, [], onNew), page);
  assert.deepEqual(withoutEraCopies(page, [], onOld), [
    at(12.93, 66.45),
    at(13.11, 64.83),
    at(13.65, 65.91),
    at(17.61, 73.66),
    at(19.23, 59.43),
  ]);
});

test("a page-only place stands; the gathering addon's old-frame nodes give way to the clean one", () => {
  assert.deepEqual(
    mergeEntity("npc", 1, { "wowhead-page": { spawns: [at(81.4, 58.2)] } }, { redrawn: maps })
      .record.fields.spawns,
    [at(81.4, 58.2)],
  );
  const node = {
    gatherlite: { spawns: [at(81.4, 59.4), at(10, 10)] },
    questie: { spawns: [at(71.6, 49.8)] },
  };
  assert.deepEqual(mergeEntity("object", 2, node, { redrawn: maps }).record.fields.spawns, [
    at(71.6, 49.8),
  ]);
});

test("a danger list's mobs on an old map are put on the new one by their spawns, one already on it stays (Borelgore, Arra'chea)", () => {
  const dangers = {
    Horde: {
      1423: [
        {
          name: "Borelgore <Boss>",
          x: 0.545,
          y: 0.318,
          path: [
            [0.545, 0.318],
            [0.814, 0.594],
          ],
        },
        { name: "Unknown", x: 0.5, y: 0.5 },
      ],
      1412: [{ name: "Arra'chea", x: 0.506, y: 0.246 }],
      1411: [{ name: "Borelgore <Boss>", x: 0.1, y: 0.1 }],
    },
  };
  const spawns = { "Borelgore <Boss>": [at(47.6, 25.1)], "Arra'chea": [at(50, 25, 1412)] };
  const placed = dangersToForever(dangers, (name) => spawns[name], maps).Horde;
  assert.deepEqual(placed[1423][0], {
    name: "Borelgore <Boss>",
    x: 0.4739,
    y: 0.2485,
    path: [
      [0.4739, 0.2485],
      [0.7159, 0.4971],
    ],
  });
  assert.deepEqual(
    [placed[1423][1], placed[1412], placed[1411]],
    [dangers.Horde[1423][1], dangers.Horde[1412], dangers.Horde[1411]],
  );
});

test("a gather node on an old map goes where the store has the node on the new one", () => {
  const nodes = { 1731: { 1423: [0.814, 0.594, 0.2, 0.2], 1411: [0.5, 0.5] } };
  assert.deepEqual(nodesInForever(nodes, new Map([[1731, [at(71.6, 49.8), at(20.3, 20)]]]), maps), {
    1731: { 1423: [0.716, 0.498, 0.2, 0.2], 1411: [0.5, 0.5] },
  });
});
