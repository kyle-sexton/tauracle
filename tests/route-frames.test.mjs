import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { compileGuideText, zoneIds } from '../tools/route.mjs';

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
const zones = zoneIds(['    [215] = 1412, -- Mulgore', '    [44] = 1433, -- Redridge Mountains', '    [1519] = 1453, -- Stormwind City'].join('\n'));

test('a map point RestedXP writes in the Classic frame on Mulgore, Redridge or Stormwind lands where its world point is', () => {
  const pairs = [
    ['Mulgore,44.92,77.12', 1412, -259.85, -2914.28],
    ['Redridge Mountains,26.8,44.8', 1433, -2152.62, -9223.67],
    ['1433,51.846,45.116', 1433, -2696.32, -9228.24],
    ['StormwindClassic,53.612,59.764', 1453, 660.28, -8814.55],
    ['Stormwind City,53.612,59.764', 1453, 660.28, -8814.55],
    ['1453,43.070,26.155', 1453, 801.99, -8513.29],
  ];
  const text = ['#name Frames', ...pairs.flatMap(([named]) => ['step', `    .goto ${named}`]),
    'step', '    .goto StormwindNew,21.8,56.2', 'step', '    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12',
    'step', '    .line Mulgore,44.92,77.12,45,77', '    .pin Redridge Mountains,26.8,44.8,Inn'].join('\n');
  const { guide } = compileGuideText(text, { variant: 'standard', zones });
  pairs.forEach(([named, uiMapId, wy, wx], i) => {
    const p = guide.steps[i].point;
    assert.equal(p.uiMapId, uiMapId, named);
    assert.ok(yards(uiMapId, [p.zx, p.zy], onMap(uiMapId, wy, wx)) < 1, `${named} -> ${p.zx},${p.zy}`);
  });
  assert.deepEqual([guide.steps[6].point.zx, guide.steps[6].point.zy], [0.218, 0.562], 'StormwindNew is already the Forever frame');
  const world = guide.steps[7].point;
  assert.ok(yards(1412, [world.zx, world.zy], onMap(1412, world.x, world.y)) < 1, 'a world point keeps its comment fallback in the Forever frame');
  assert.ok(yards(1412, guide.steps[8].lines[0].points[0], onMap(1412, -259.85, -2914.28)) < 1, '.line');
  assert.ok(yards(1433, [guide.steps[8].pins[0].x, guide.steps[8].pins[0].y], onMap(1433, -2152.62, -9223.67)) < 1, '.pin');
});

const rxp = 'C:/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns/RXPGuides';
test('every installed Classic-frame comment on Mulgore, Redridge and Stormwind compiles onto its world point', { skip: !existsSync(rxp) && 'RXPGuides not installed' }, () => {
  const files = [];
  const walk = (d) => { for (const f of readdirSync(d)) { const p = join(d, f); if (statSync(p).isDirectory()) walk(p); else if (p.endsWith('.lua')) files.push(p); } };
  walk(rxp);
  let checked = 0, worst = 0;
  for (const f of files) {
    for (const m of readFileSync(f, 'utf8').matchAll(/\.goto ((1412|1433|1453)\/\d+,([-\d.]+),([-\d.]+)--c:[^,\r\n]+,[\d.]+,[\d.]+)/g)) {
      const uiMapId = Number(m[2]);
      const { guide } = compileGuideText(`#name F\nstep\n    .goto ${m[1]}`, { zones });
      const p = guide.steps[0].point;
      worst = Math.max(worst, yards(uiMapId, [p.zx, p.zy], onMap(uiMapId, Number(m[3]), Number(m[4]))));
      checked += 1;
    }
  }
  assert.ok(checked > 800, `checked ${checked}`);
  assert.ok(worst < 1, `worst ${worst.toFixed(1)} yd`);
});
