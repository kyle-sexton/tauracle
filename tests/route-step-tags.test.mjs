import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { compileGuideText } from '../tools/route.mjs';
import { createEngine } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const compile = (lines, variant) =>
  compileGuideText(
    ['#name 1-6 Test', 'step', ...lines.map((l) => `    ${l}`), '    .accept 1'].join('\n'),
    { variant },
  ).guide.steps;

let lua;
test.before(async () => {
  lua = await createEngine();
  await lua.doString('__addon_ns = {}');
  for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua']) {
    lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
});
test.after(() => lua.global.close());

async function forClasses(step) {
  const out = [];
  for (const cls of ['WARRIOR', 'PALADIN', 'PRIEST', 'MAGE']) {
    lua.global.set('__filter', step.filter ?? null);
    await lua.doString(
      `__fits = __addon_ns.RouteFilter.Applies(__filter, { class = "${cls}", race = "Human", faction = "Alliance", level = 5 })`,
    );
    if (lua.global.get('__fits')) out.push(cls);
  }
  return out;
}

test('#season keeps a step whose list names season 0', () => {
  assert.equal(compile(['#season 0,1']).length, 1);
  assert.equal(compile(['#season 0;2']).length, 1);
  assert.equal(compile(['#season 2']).length, 0);
});

test('a filtered gating tag hides the step only from the characters it fits', async () => {
  assert.deepEqual(await forClasses(compile(['#season 2 << Priest/Mage'])[0]), [
    'WARRIOR',
    'PALADIN',
  ]);
  assert.deepEqual(await forClasses(compile(['#xprate >1.49 << Mage'])[0]), [
    'WARRIOR',
    'PALADIN',
    'PRIEST',
  ]);
  assert.deepEqual(await forClasses(compile(['#hardcore << !Paladin'])[0]), ['PALADIN']);
  assert.equal(compile(['#hardcore << !Paladin'], 'survival')[0].filter, undefined);
});

test('the first #xprate line that fits wins, and the step filter still holds', async () => {
  const [step] = compile(['#xprate <1.5 << Mage', '#xprate >1.5']);
  assert.deepEqual(await forClasses(step), ['MAGE']);
  const [filtered] = compileGuideText(
    ['#name 1-6 Test', 'step << Priest/Mage', '    #season 2 << Priest', '    .accept 1'].join(
      '\n',
    ),
  ).guide.steps;
  assert.deepEqual(await forClasses(filtered), ['MAGE']);
});

test('#xprate ranges and bare rates follow XpRateCheck at rate 1', () => {
  assert.equal(compile(['#xprate 0.5-1.5']).length, 1);
  assert.equal(compile(['#xprate 1.5-1.99']).length, 0);
  assert.equal(compile(['#xprate 1.2']).length, 0);
  assert.equal(compile(['#xprate <1.5']).length, 1);
});

test('#optional with a filter is optional only for the characters it fits', () => {
  const [step] = compile(['#optional << Paladin']);
  assert.equal(step.optional, undefined);
  assert.deepEqual(step.optionalIf, [{ filter: 'Paladin' }]);
  assert.equal(compile(['#optional << Paladin', '#optional'])[0].optional, true);
});

test('#level waits for the level as a minlevel guard', () => {
  assert.deepEqual(compile(['#level 10'])[0].guards, [{ kind: 'minlevel', level: 10 }]);
});

test('a reward split that leaves a class out gains a turn-in, without a reward, for the classes it misses', async () => {
  const [step] = compileGuideText(
    [
      '#name 9-13 Test',
      'step',
      '    .turnin 92880,1 >>Turn in Return to Valanaar << Warrior/Paladin',
      '    .turnin 92880,2 >>Turn in Return to Valanaar << Rogue',
      '    .turnin 92880,3 >>Turn in Return to Valanaar << Hunter/Mage/Druid/Priest/Warlock',
    ].join('\n'),
  ).guide.steps;
  const cover = step.elements[3];
  assert.equal(step.elements.length, 4);
  assert.deepEqual(
    { ...cover, filter: undefined },
    { kind: 'turnin', questId: 92880, text: 'Turn in Return to Valanaar', filter: undefined },
  );
  const fits = [];
  for (const cls of [
    'WARRIOR',
    'PALADIN',
    'ROGUE',
    'HUNTER',
    'MAGE',
    'DRUID',
    'PRIEST',
    'WARLOCK',
    'SHAMAN',
  ]) {
    lua.global.set('__filter', cover.filter);
    await lua.doString(
      `__fits = __addon_ns.RouteFilter.Applies(__filter, { class = "${cls}", race = "Skyborne", faction = "Alliance", level = 12 })`,
    );
    if (lua.global.get('__fits')) fits.push(cls);
  }
  assert.deepEqual(fits, ['SHAMAN']);
});
