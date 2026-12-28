import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { checkTypedFrames, compileGuideText, installedAddons, zoneIds } from "../tools/route.mjs";
import { defaultFrames } from "../tools/route-audit.mjs";
import { skipIf } from "./skip-if.mjs";

const FOREVER = {
  1412: [2479.167, 266.666, 6154.167, 4102.083],
  1433: [-1681.25, -8575, 2170.834, 1447.916],
  1453: [1722.92, -7995.83, 1737.504, 1158.34],
};
const onMap = (uiMapId, wy, wx) => {
  const [left, top, w, h] = FOREVER[uiMapId];
  return [(left - wy) / w, (top - wx) / h];
};
const yards = (uiMapId, a, b) => {
  const [, , w, h] = FOREVER[uiMapId];
  return Math.hypot((a[0] - b[0]) * w, (a[1] - b[1]) * h);
};
const zones = zoneIds(
  [
    "    [215] = 1412, -- Mulgore",
    "    [44] = 1433, -- Redridge Mountains",
    "    [1519] = 1453, -- Stormwind City",
  ].join("\n"),
);

test("a map point RestedXP writes in the Classic frame on Mulgore, Redridge or Stormwind lands where its world point is", () => {
  const pairs = [
    ["Mulgore,44.92,77.12", 1412, -259.85, -2914.28],
    ["Redridge Mountains,26.8,44.8", 1433, -2152.62, -9223.67],
    ["1433,51.846,45.116", 1433, -2696.32, -9228.24],
    ["StormwindClassic,53.612,59.764", 1453, 660.28, -8814.55],
    ["Stormwind City,53.612,59.764", 1453, 660.28, -8814.55],
    ["1453,43.070,26.155", 1453, 801.99, -8513.29],
  ];
  const text = [
    "#name Frames",
    ...pairs.flatMap(([named]) => ["step", `    .goto ${named}`]),
    "step",
    "    .goto StormwindNew,21.8,56.2",
    "step",
    "    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12",
    "step",
    "    .line Mulgore,44.92,77.12,45,77",
    "    .pin Redridge Mountains,26.8,44.8,Inn",
  ].join("\n");
  const { guide } = compileGuideText(text, { variant: "standard", zones });
  pairs.forEach(([named, uiMapId, wy, wx], i) => {
    const p = guide.steps[i].point;
    assert.equal(p.uiMapId, uiMapId, named);
    assert.ok(
      yards(uiMapId, [p.zx, p.zy], onMap(uiMapId, wy, wx)) < 1,
      `${named} -> ${p.zx},${p.zy}`,
    );
  });
  assert.deepEqual(
    [guide.steps[6].point.zx, guide.steps[6].point.zy],
    [0.218, 0.562],
    "StormwindNew is already the Forever frame",
  );
  const world = guide.steps[7].point;
  assert.ok(
    yards(1412, [world.zx, world.zy], onMap(1412, world.x, world.y)) < 1,
    "a world point keeps its comment fallback in the Forever frame",
  );
  assert.ok(
    yards(1412, guide.steps[8].lines[0].points[0], onMap(1412, -259.85, -2914.28)) < 1,
    ".line",
  );
  assert.ok(
    yards(
      1433,
      [guide.steps[8].pins[0].x, guide.steps[8].pins[0].y],
      onMap(1433, -2152.62, -9223.67),
    ) < 1,
    ".pin",
  );
});

const frames = defaultFrames();
test(
  "the map boxes typed for the guides are the client's, and a box the client moved stops the compile",
  skipIf(!frames && "no client map tables (node tools/forever/db2.mjs)"),
  () => {
    checkTypedFrames(frames);
    for (const moved of [1412, 1433, 1453, 1439, 1448]) {
      const patched = {
        toWorld: (id, x, y) => {
          const w = frames.toWorld(id, x, y);
          return id === moved ? { ...w, x: w.x + 5 } : w;
        },
      };
      assert.throws(
        () => checkTypedFrames(patched),
        new RegExp(`map ${moved} .*tools/route\\.mjs`),
        String(moved),
      );
    }
    assert.throws(
      () =>
        checkTypedFrames({
          toWorld: (id, x, y) => (id === 1448 ? null : frames.toWorld(id, x, y)),
        }),
      /map 1448 /,
    );
  },
);

const addons = installedAddons();
const rxp = addons && join(addons, "RXPGuides");
const noRxp = !(rxp && existsSync(rxp)) && "RXPGuides not installed";
test(
  "every installed Classic-frame comment on Mulgore, Redridge and Stormwind compiles onto its world point",
  skipIf(noRxp),
  () => {
    const files = readdirSync(rxp, {
      recursive: true,
      withFileTypes: true,
    }).filter((f) => f.isFile() && f.name.endsWith(".lua"));
    let checked = 0;
    for (const file of files) {
      const path = join(file.parentPath, file.name);
      const points = [
        ...readFileSync(path, "utf8").matchAll(
          /\.goto ((1412|1433|1453)\/\d+,([-\d.]+),([-\d.]+)--c:[^,\r\n]+,[\d.]+,[\d.]+)/g,
        ),
      ];
      if (!points.length) continue;
      const text = ["#name Frames", ...points.flatMap((m) => ["step", `    .goto ${m[1]}`])].join(
        "\n",
      );
      const { guide } = compileGuideText(text, { zones });
      assert.equal(guide.steps.length, points.length, path);
      points.forEach(([, point, map, wy, wx], i) => {
        const p = guide.steps[i].point;
        assert.equal(p.uiMapId, Number(map), point);
        assert.ok(yards(map, [p.zx, p.zy], onMap(map, Number(wy), Number(wx))) < 1, point);
      });
      checked += points.length;
    }
    assert.ok(checked > 800, `checked ${checked}`);
  },
);

const darkshoreZones = zoneIds(
  ["    [148] = 1439, -- Darkshore", "    [361] = 1448, -- Felwood"].join("\n"),
);

test("a guide's point on a neighbor map whose rectangle overlaps the guide's own zone compiles onto that zone", () => {
  const text = [
    "#name Darkshore",
    ...Array.from({ length: 3 }, () => ["step", "    .goto Darkshore,36.6,45.6"]).flat(),
    "step",
    "    .goto Felwood,19.10,20.63",
    "step",
    "    .goto 1448/1,577.92,6371.65",
  ].join("\n");
  const { guide } = compileGuideText(text, { zones: darkshoreZones });
  const [felwood, world] = [guide.steps[3].point, guide.steps[4].point];
  assert.equal(felwood.uiMapId, 1439);
  assert.equal(felwood.zone, "Darkshore");
  assert.ok(
    Math.abs(felwood.zx - 0.366) < 0.002 && Math.abs(felwood.zy - 0.456) < 0.002,
    `${felwood.zx},${felwood.zy}`,
  );
  assert.deepEqual(
    [world.uiMapId, world.x, world.y, world.space],
    [1439, 577.92, 6371.65, "world"],
  );
  const felwoodGuide = [
    "#name Felwood",
    "step",
    "    .goto Felwood,34.4,53.6",
    "step",
    "    .goto Felwood,19.10,20.63",
  ].join("\n");
  const own = compileGuideText(felwoodGuide, { zones: darkshoreZones }).guide.steps;
  assert.deepEqual(
    own.map((s) => [s.point.uiMapId, s.point.zx, s.point.zy]),
    [
      [1448, 0.344, 0.536],
      [1448, 0.191, 0.2063],
    ],
  );
});

test("no installed Darkshore guide compiles a point onto Felwood", skipIf(noRxp), () => {
  const files = [
    join(rxp, "Guides/SurvivalGuide/A-Classic-Alliance-11-20.lua"),
    join(rxp, "Guides/SurvivalGuide/A-Classic-Alliance-11-16_NightElf.lua"),
    join(rxp, "Guides/forever/Alliance-11-20.lua"),
    join(rxp, "Guides/forever/Alliance-Mage-12-21.lua"),
  ];
  let guides = 0;
  for (const f of files) {
    for (const body of readFileSync(f, "utf8")
      .split(/RXPGuides\.RegisterGuide\(/)
      .slice(1)) {
      const { guide } = compileGuideText(body, {
        variant: f.includes("Survival") ? "survival" : "standard",
        zones: darkshoreZones,
      });
      if (!/Darkshore/.test(guide.name ?? "")) continue;
      guides += 1;
      const points = guide.steps.flatMap((s) => [s.point, ...(s.points ?? [])]);
      assert.ok(!points.some((p) => p?.uiMapId === 1448), guide.name);
    }
  }
  assert.ok(guides >= 5, `guides ${guides}`);
});
