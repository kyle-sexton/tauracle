import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  AuthorityError,
  decide,
  loadAuthority,
  ruleFor,
  validateAuthority,
} from '../tools/forever/vet.mjs';
import { mergeEntity, normalize } from '../tools/forever/normalize.mjs';
import { formatReport, reportOf } from '../tools/forever.mjs';

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-vet-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const table = (fields, extraTypes = {}) => ({
  version: 1,
  types: {
    '*': { '*': { order: ['a', 'b'] } },
    ...extraTypes,
    t: { '*': { order: ['a'] }, ...fields },
  },
});
const ruleOf = (rule) => ruleFor(validateAuthority(table({ f: rule })), 't', 'f');
const run = (rule, values, flags = {}) => {
  const candidates = Object.fromEntries(
    Object.entries(values).map(([s, value]) => [s, { value, ...flags[s] }]),
  );
  const compare = (x, y) =>
    typeof values[x] !== typeof values[y] ? undefined : values[x] !== values[y];
  return decide(ruleOf(rule), candidates, compare);
};
const brief = (d) =>
  d && { winner: d.winner, basis: d.basis, unresolved: d.unresolved, disagree: d.disagree };

test('the committed data/authority.json loads; a field falls back to its type\'s "*", then to the "*" type', () => {
  const authority = loadAuthority();
  assert.deepEqual(ruleFor(authority, 'quest', 'start').tiers, [
    ['observed'],
    ['foreverdb'],
    ['wowhead-page'],
    ['questie', 'rxp', 'whatstraining', 'gatherlite', 'pawn', 'nextstep', 'foreverdb-unseen'],
  ]);
  assert.equal(ruleFor(authority, 'quest', 'category2'), authority.types.quest['*']);
  assert.equal(ruleFor(authority, 'item', 'name'), authority.types['*']['*']);
});

test('an uncounted source lends no support: the tie it would have broken stays unresolved, and it still wins alone', () => {
  const rule = { order: [['a', 'b'], 'copy'] };
  assert.equal(run(rule, { a: 1, b: 2, copy: 2 }).winner, 'b');
  assert.deepEqual(brief(run({ ...rule, uncounted: ['copy'] }, { a: 1, b: 2, copy: 2 })), {
    winner: 'a',
    basis: 'preference',
    unresolved: true,
    disagree: ['b', 'copy'],
  });
  assert.equal(run({ ...rule, uncounted: ['copy'] }, { copy: 2 }).winner, 'copy');
});

const BAD = [
  [
    'a version other than 1',
    (j) => {
      j.version = 2;
    },
    'version',
  ],
  [
    'no "*" type',
    (j) => {
      delete j.types['*'];
    },
    'types.*',
  ],
  [
    'a type without its "*" rule',
    (j) => {
      delete j.types.t['*'];
    },
    'types.t.*',
  ],
  [
    'an unknown top-level key',
    (j) => {
      j.order = [];
    },
    'order',
  ],
  [
    'an empty order',
    (j) => {
      j.types.t.f = { order: [] };
    },
    'types.t.f.order',
  ],
  [
    'a tier that is not names',
    (j) => {
      j.types.t.f = { order: ['a', [1]] };
    },
    'types.t.f.order[1]',
  ],
  [
    'a source listed twice',
    (j) => {
      j.types.t.f = { order: ['a', ['b', 'a']] };
    },
    'types.t.f.order',
  ],
  [
    'an unknown rule key',
    (j) => {
      j.types.t.f = { order: ['a'], winner: 'a' };
    },
    'types.t.f.winner',
  ],
  [
    'agreement not a boolean',
    (j) => {
      j.types.t.f = { order: ['a'], agreement: 'yes' };
    },
    'types.t.f.agreement',
  ],
  [
    'an unknown unlisted policy',
    (j) => {
      j.types.t.f = { order: ['a'], unlisted: 'first' };
    },
    'types.t.f.unlisted',
  ],
  [
    'an uncounted source outside the order',
    (j) => {
      j.types.t.f = { order: ['a'], uncounted: ['b'] };
    },
    'types.t.f.uncounted',
  ],
  [
    'a baseline outside the order',
    (j) => {
      j.types.t.f = { order: ['a'], baseline: 'q' };
    },
    'types.t.f.baseline',
  ],
  [
    'a tie-break of an unknown kind',
    (j) => {
      j.types.t.f = {
        order: ['a', 'b', 'c'],
        tiebreak: [{ kind: 'vote', witness: 'c', flag: 'seen', prefer: 'b', over: 'a' }],
      };
    },
    'types.t.f.tiebreak[0].kind',
  ],
  [
    'a tie-break witness outside the order',
    (j) => {
      j.types.t.f = {
        order: ['a', 'b'],
        tiebreak: [{ kind: 'witness', witness: 'c', flag: 'seen', prefer: 'b', over: 'a' }],
      };
    },
    'types.t.f.tiebreak[0].witness',
  ],
  [
    'a tie-break naming one source twice',
    (j) => {
      j.types.t.f = {
        order: ['a', 'b'],
        tiebreak: [{ kind: 'witness', witness: 'b', flag: 'seen', prefer: 'b', over: 'a' }],
      };
    },
    'types.t.f.tiebreak[0]',
  ],
];
for (const [name, edit, at] of BAD) {
  test(`a bad authority table fails to load, naming the entry: ${name}`, () => {
    const json = table({ f: { order: ['a', 'b'] } });
    edit(json);
    assert.throws(
      () => validateAuthority(json, 'x.json'),
      (e) =>
        e instanceof AuthorityError &&
        e.code === 'BAD_AUTHORITY' &&
        e.message.startsWith(`x.json: ${at}: `),
    );
  });
}

test('a missing or unparsable authority file fails with BAD_AUTHORITY', (t) => {
  const dir = sandbox(t);
  assert.throws(() => loadAuthority(join(dir, 'none.json')), { code: 'BAD_AUTHORITY' });
  writeFileSync(join(dir, 'bad.json'), '{ "version": 1,');
  assert.throws(() => loadAuthority(join(dir, 'bad.json')), { code: 'BAD_AUTHORITY' });
});

test('order: a higher tier wins a disagreement outright; one source is single, agreeing sources are unanimous', () => {
  assert.deepEqual(brief(run({ order: ['a', 'b'] }, { a: 'x', b: 'y' })), {
    winner: 'a',
    basis: 'authority',
    unresolved: false,
    disagree: ['b'],
  });
  assert.deepEqual(brief(run({ order: ['a', 'b'] }, { b: 'y' })), {
    winner: 'b',
    basis: 'single',
    unresolved: false,
    disagree: [],
  });
  assert.deepEqual(brief(run({ order: ['a', 'b'] }, { a: 'x', b: 'x' })), {
    winner: 'a',
    basis: 'unanimous',
    unresolved: false,
    disagree: [],
  });
});

test('unlisted "last": an unlisted source ranks after every listed one, unlisted ones by name; "ignore" drops them', () => {
  assert.equal(run({ order: ['a'] }, { z: 'x', m: 'y' }).winner, 'm');
  assert.equal(run({ order: ['a'] }, { z: 'x', a: 'y' }).winner, 'a');
  assert.equal(run({ order: ['a'], unlisted: 'ignore' }, { z: 'x' }), null);
  assert.deepEqual(run({ order: ['a'], unlisted: 'ignore' }, { z: 'x', a: 'y' }).ranked, ['a']);
});

test('agreement: inside a tier the value more sources share wins, lower tiers counting; a tie stays with preference, unresolved', () => {
  const rule = { order: [['p', 't', 'l'], 'q'] };
  assert.deepEqual(brief(run(rule, { p: 'x', t: 'y', l: 'y' })), {
    winner: 't',
    basis: 'agreement',
    unresolved: false,
    disagree: ['p'],
  });
  assert.deepEqual(brief(run(rule, { p: 'x', t: 'y', q: 'y' })), {
    winner: 't',
    basis: 'agreement',
    unresolved: false,
    disagree: ['p'],
  });
  assert.deepEqual(brief(run(rule, { p: 'x', t: 'y' })), {
    winner: 'p',
    basis: 'preference',
    unresolved: true,
    disagree: ['t'],
  });
  assert.deepEqual(brief(run(rule, { p: 'x', t: 'x', q: 'y' })), {
    winner: 'p',
    basis: 'authority',
    unresolved: false,
    disagree: ['q'],
  });
});

test("agreement false: the tier's first source wins and any disagreement inside the tier is unresolved", () => {
  assert.deepEqual(
    brief(run({ order: [['p', 't', 'l']], agreement: false }, { p: 'x', t: 'y', l: 'y' })),
    { winner: 'p', basis: 'preference', unresolved: true, disagree: ['t', 'l'] },
  );
});

test('values that cannot be compared are neither agreement nor disagreement', () => {
  assert.deepEqual(brief(run({ order: [['p', 't']] }, { p: 'x', t: 3 })), {
    winner: 'p',
    basis: 'unanimous',
    unresolved: false,
    disagree: [],
  });
});

test('witness tie-break: a flagged witness that agrees with the lower source and not the winner hands it the field', () => {
  const rule = {
    order: ['w', 'q', 'f'],
    tiebreak: [
      { kind: 'witness', witness: 'f', flag: 'seen', prefer: 'q', over: 'w', label: 'f saw q' },
    ],
  };
  const fired = run(rule, { w: 'x', q: 'y', f: 'y' }, { f: { seen: true } });
  assert.deepEqual(
    { ...brief(fired), tieBreak: fired.tieBreak },
    { winner: 'q', basis: 'tiebreak', unresolved: false, disagree: ['w'], tieBreak: 'f saw q' },
  );
  for (const [why, values, flags] of [
    ['flag not true', { w: 'x', q: 'y', f: 'y' }, { f: { seen: null } }],
    ['witness agrees with the winner', { w: 'x', q: 'y', f: 'x' }, { f: { seen: true } }],
    ['no disagreement to break', { w: 'x', q: 'x', f: 'x' }, { f: { seen: true } }],
  ])
    assert.equal(run(rule, values, flags).winner, 'w', why);
});

test("baseline: the decision says whether the winner changes the baseline source's value", () => {
  const rule = { order: ['w', 'q'], baseline: 'q' };
  assert.equal(run(rule, { w: 'x', q: 'y' }).changesBaseline, true);
  assert.equal(run(rule, { w: 'x', q: 'x' }).changesBaseline, false);
  assert.equal(run(rule, { w: 'x' }).changesBaseline, true);
  assert.equal(run(rule, { q: 'y' }).changesBaseline, false);
});

test("mergeEntity stores no winner for an unsettled field and keeps every source's value under unresolved", () => {
  const authority = validateAuthority({
    version: 1,
    types: { '*': { '*': { order: ['db2', ['wowhead-page', 'wowhead-tooltip']] } } },
  });
  const { record, unresolvedFields } = mergeEntity(
    'npc',
    1,
    { 'wowhead-page': { level: 10, name: 'A' }, 'wowhead-tooltip': { level: 12, name: 'A' } },
    { authority },
  );
  assert.deepEqual(unresolvedFields, ['level']);
  assert.deepEqual(record.unresolved, { level: { 'wowhead-page': 10, 'wowhead-tooltip': 12 } });
  assert.deepEqual(record.fields, { name: 'A' });
  assert.deepEqual(record.sources, { name: 'wowhead-page' });
});

test('mergeEntity ranks a ForeverDB record seen in Forever above Wowhead and an unseen one with QuestieDB', () => {
  const authority = validateAuthority({
    version: 1,
    types: {
      '*': { '*': { order: ['foreverdb', 'wowhead-page', ['questie', 'foreverdb-unseen']] } },
    },
  });
  const seen = mergeEntity(
    'npc',
    1,
    { foreverdb: { name: 'Seen', seenInForever: true }, 'wowhead-page': { name: 'Page' } },
    { authority },
  ).record;
  assert.deepEqual([seen.fields.name, seen.sources.name], ['Seen', 'foreverdb']);
  const unseen = mergeEntity(
    'npc',
    2,
    { foreverdb: { name: 'Old', seenInForever: false }, 'wowhead-page': { name: 'Page' } },
    { authority },
  ).record;
  assert.deepEqual([unseen.fields.name, unseen.sources.name], ['Page', 'wowhead-page']);
  const classic = mergeEntity(
    'npc',
    3,
    { foreverdb: { name: 'Old' }, questie: { name: 'Older' } },
    { authority },
  ).record;
  assert.equal(classic.fields.name, undefined);
  assert.deepEqual(classic.unresolved, { name: { questie: 'Older', 'foreverdb-unseen': 'Old' } });
});

function writeSource(root, source, records) {
  const dir = join(root, 'out', source);
  mkdirSync(dir, { recursive: true });
  writeFileSync(
    join(dir, 'npc.jsonl'),
    `${records.map((r) => JSON.stringify({ ...r, type: 'npc', source, hash: 'h' })).join('\n')}\n`,
  );
  writeFileSync(join(dir, 'manifest.json'), JSON.stringify({ source, types: { npc: {} } }));
}

test('normalize counts unresolved fields per type with example ids, and the report lists them in its unresolved section', async (t) => {
  const root = sandbox(t);
  writeSource(
    root,
    'wowhead-page',
    [1, 2, 3, 4, 5, 6, 7].map((id) => ({ id, fields: { level: 10 } })),
  );
  writeSource(
    root,
    'wowhead-tooltip',
    [1, 2, 3, 4, 5, 6, 7].map((id) => ({ id, fields: { level: id === 7 ? 10 : 11 } })),
  );
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const manifest = JSON.parse(readFileSync(join(root, 'store', 'manifest.json'), 'utf8'));
  assert.deepEqual(manifest.types.npc.unresolved, { level: 6 });
  assert.deepEqual(manifest.types.npc.unresolvedIds, { level: [1, 2, 3, 4, 5] });
  const text = formatReport(reportOf(manifest));
  assert.match(text, /^unresolved \(disagreements no data\/authority\.json rule settles/m);
  assert.match(text, /^ {2}npc level=6 e\.g\. 1,2,3,4,5$/m);
});

test('the unresolved section says none when every disagreement is settled, and names a store merged before the table', () => {
  const settled = formatReport(
    reportOf({ types: { npc: { collected: 1, unresolved: {}, unresolvedIds: {} } } }),
  );
  assert.match(settled, /^unresolved .*\n {2}none$/m);
  const old = formatReport(reportOf({ types: { npc: { collected: 1 } } }));
  assert.match(old, /^ {2}npc: not recorded/m);
});

const spawn = (x) => ({ spawns: [{ uiMapId: 1413, x, y: 50 }] });

test('ore and herb places come from the gathering addon before the quest database', () => {
  assert.equal(
    mergeEntity('object', 1731, { gatherlite: spawn(40), questie: spawn(60) }).record.sources
      .spawns,
    'gatherlite',
  );
  assert.equal(
    mergeEntity('npc', 1731, { gatherlite: spawn(40), questie: spawn(60) }).record.sources.spawns,
    undefined,
    'of equal rank for NPCs',
  );
});

for (const type of ['npc', 'object']) {
  test(`ForeverDB's ${type} places repeat the quest database's and break no tie between two pages`, () => {
    const pages = { 'wowhead-tooltip': spawn(40), 'wowhead-list': spawn(60) };
    assert.ok(
      mergeEntity(type, 1, { ...pages, foreverdb: { ...spawn(60), seenInForever: true } }).record
        .unresolved.spawns,
    );
    assert.equal(
      mergeEntity(type, 1, { ...pages, questie: spawn(60) }).record.sources.spawns,
      'wowhead-list',
    );
  });
}
