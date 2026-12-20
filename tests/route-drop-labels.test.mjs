import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  adviceForOtherQuests,
  compileGuideText,
  completeTargets,
  keepKnownQuests,
} from '../tools/route.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const guideOf = (steps) =>
  compileGuideText(
    ['#name 26-30 Test', ...steps.flatMap((s) => ['step', ...s.map((l) => `    ${l}`)])].join('\n'),
  ).guide;
const view = (guide) =>
  guide.steps.map((s) =>
    Object.fromEntries(
      Object.entries({
        q: s.elements.find((e) => e.questId)?.questId,
        label: s.label,
        labelIf: s.labelIf,
        labels: s.labels,
      }).filter(([, v]) => v !== undefined),
    ),
  );

const KNOWN = new Set([1, 2, 3, 4]);
const CASES = [
  {
    shape: 'a dropped labelled step mid-guide gives its label to the next kept step',
    steps: [
      ['#completewith steelsnap', '.complete 1,1'],
      ['#label steelsnap', '.complete 9433,1'],
      ['.accept 2'],
      ['.accept 3'],
    ],
    want: [{ q: 1 }, { q: 2, labels: [[{ value: 'steelsnap' }]] }, { q: 3 }],
  },
  {
    shape: 'a dropped labelled step at the guide end gives its label to the previous kept step',
    steps: [
      ['#completewith done', '.complete 1,1'],
      ['.accept 2'],
      ['#label done', '.complete 9433,1'],
    ],
    want: [{ q: 1 }, { q: 2, labels: [[{ value: 'done' }]] }],
  },
  {
    shape: 'a kept step with its own label keeps it and gains the dropped one',
    steps: [
      ['#label first', '.complete 9433,1'],
      ['#label own', '.accept 2'],
    ],
    want: [{ q: 2, label: 'own', labels: [[{ value: 'first' }]] }],
  },
  {
    shape: "a dropped step's filtered label goes on with its filter",
    steps: [['#label A << Horde', '#label B', '.complete 9433,1'], ['.accept 2']],
    want: [{ q: 2, labels: [[{ value: 'A', filter: 'Horde' }, { value: 'B' }]] }],
  },
  {
    shape: 'labels of two dropped steps in a row both land on the next kept step',
    steps: [['#label one', '.complete 9433,1'], ['#label two', '.accept 9434'], ['.accept 2']],
    want: [{ q: 2, labels: [[{ value: 'one' }], [{ value: 'two' }]] }],
  },
];

for (const c of CASES) {
  test(`dropped steps keep their labels: ${c.shape}`, () => {
    const guide = guideOf(c.steps);
    keepKnownQuests(guide, KNOWN);
    assert.deepEqual(view(guide), c.want);
  });
}

test('a giver named only for a dropped quest leaves the step with it, one who gives a kept quest stays', () => {
  const guide = guideOf([
    [
      '>> Accept quests',
      '.target Magistrix Elosai',
      '>>Talk to |cRXP_FRIENDLY_Magistrix Elosai|r',
      '.accept 9431 >> Accept A',
      '.accept 2 >> Accept B',
    ],
    [
      '.target Rau',
      '>>Talk to |cRXP_FRIENDLY_Rau|r',
      '.turnin 9434 >> Turn in C',
      '.accept 3 >> Accept D',
    ],
  ]);
  keepKnownQuests(guide, KNOWN);
  const quests = new Map([
    [2, { id: 2, starters: [], startObject: 'Wanted Poster' }],
    [3, { id: 3, starters: [10] }],
  ]);
  completeTargets(
    guide.steps,
    quests,
    new Map([[10, { id: 10, name: 'Rau', points: [] }]]),
    'Horde',
    { toWorld: () => null },
  );
  assert.deepEqual(
    guide.steps.map((s) => [s.text, ...s.elements.filter((e) => e.kind === 'target')]),
    [['Accept quests. Accept at Wanted Poster'], ['Talk to Rau', { kind: 'target', name: 'Rau' }]],
  );
});

test('a sentence about the items of another quest of the guide is kept apart from the step text, with that quest', () => {
  const eggs = new Map([
    [1, { id: 1, objectives: [{ kind: 'item', name: 'Highperch Wyvern Egg' }] }],
    [2, { id: 2, objectives: [] }],
  ]);
  const guide = guideOf([
    [
      '>>Start it when ready. Try to have 5-6 eggs before starting. Talk to Rau',
      '.accept 2 >> Accept B',
    ],
    ['>>Make sure you have 10 eggs.', '.complete 1,1'],
    ['>>You have 45 minutes to finish.', '.accept 2'],
  ]);
  adviceForOtherQuests(guide.steps, eggs);
  assert.deepEqual(
    guide.steps.map((s) => [s.text, s.advice]),
    [
      [
        'Start it when ready. Talk to Rau',
        [{ text: 'Try to have 5-6 eggs before starting.', questIds: [1] }],
      ],
      ['Make sure you have 10 eggs.', undefined],
      ['You have 45 minutes to finish.', undefined],
    ],
  );
});

test('dropped steps keep their labels: a step the compiler leaves out for its variant (#hardcore on a standard route) gives its label on too', () => {
  const guide = guideOf([
    ['#completewith gone', '.complete 1,1'],
    ['#hardcore', '#label gone', '.accept 2'],
    ['.accept 3'],
  ]);
  assert.deepEqual(view(guide), [{ q: 1 }, { q: 3, labels: [[{ value: 'gone' }]] }]);
});

const ALSO = String.raw`
local P = __addon_ns.RoutePort
local guide = { name = "26-30 Test", variant = "standard", defaultfor = "Tauren", steps = {
  { elements = { { kind = "accept", questId = 7 } }, guards = {}, warnings = {}, point = { uiMapId = 1441 } },
  { elements = { { kind = "complete", questId = 1131, objective = 1 } }, guards = {}, warnings = {}, completewith = "steelsnap", text = "Keep an eye out" },
  { elements = { { kind = "accept", questId = 8 } }, guards = {}, warnings = {}, point = { uiMapId = 1441 } },
  { elements = { { kind = "accept", questId = 9 } }, guards = {}, warnings = {}, point = { uiMapId = 1441 }, labels = __carried },
} }
local ctx = { class = "DRUID", race = "Tauren", faction = __faction, level = 28, game = "FOREVER", variant = "standard" }
local steps = P.Chain({ guide }, ctx)
local st = { Done = function() return false end, InLog = function(_, q) return q == 1131 end, Complete = function() return false end,
  Objective = function() return false end, Level = function() return 28 end, Xp = function() return 0, 1000 end }
local function at(i) local a = P.Also(steps, ctx, st, i, 1441) return a and a.step.completewith or "none" end
__out = { before = at(3), after = at(4) }
`;

const RUNTIME = [
  {
    shape: 'a carried label closes the hint once the walk passes it',
    carried: '{ { { value = "steelsnap" } } }',
    faction: 'Horde',
    want: { before: 'steelsnap', after: 'none' },
  },
  {
    shape: 'a carried label filtered to Horde closes it for a Horde character',
    carried: '{ { { value = "steelsnap", filter = "Horde" } } }',
    faction: 'Horde',
    want: { before: 'steelsnap', after: 'none' },
  },
  {
    shape: 'a carried label filtered to Alliance leaves it open for a Horde character',
    carried: '{ { { value = "steelsnap", filter = "Alliance" } } }',
    faction: 'Horde',
    want: { before: 'steelsnap', after: 'steelsnap' },
  },
];

for (const c of RUNTIME) {
  test(`dropped steps keep their labels at runtime: ${c.shape}`, async () => {
    const lua = await createEngine();
    try {
      await lua.doString('__addon_ns = {}');
      for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
        lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
        await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
      }
      await lua.doString(`__carried, __faction = ${c.carried}, ${JSON.stringify(c.faction)}`);
      await lua.doString(ALSO);
      assert.deepEqual(await globalAsJson(lua, '__out'), c.want);
    } finally {
      lua.global.close();
    }
  });
}
