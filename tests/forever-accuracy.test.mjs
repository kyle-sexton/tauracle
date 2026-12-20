import { test } from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  CLEAR,
  againstRanking,
  claimsOf,
  formatAccuracy,
  formatAgainst,
  measure,
  runAccuracy,
  totals,
} from '../tools/forever/accuracy.mjs';
import { writeSource } from '../tools/forever/extract/lib.mjs';
import { validateAuthority } from '../tools/forever/vet.mjs';

const of = async (rows) =>
  measure(
    await claimsOf(
      (async function* () {
        yield* rows;
      })(),
    ),
  );
const row = (source, type, id, fields) => ({ source, type, id, fields });
const at = (uiMapId, x, y) => [{ uiMapId, x, y }];

test("the client's value decides before the game's, and a wrong claim is counted by how it is wrong", async () => {
  const { sources } = await of([
    row('client-cache', 'quest', 1, { level: 10 }),
    row('eglink', 'quest', 1, { level: 10 }),
    row('questie', 'quest', 1, { level: 12 }),
    row('eglink', 'quest', 2, { level: 20 }),
    row('questie', 'quest', 2, { level: 20 }),
  ]);
  const f = sources.questie.fields['quest.level'];
  assert.deepEqual(
    [f.client, f.game, f.wrong],
    [[0, 1], [1, 1], { 'too high': { count: 1, ids: [1] } }],
  );
  assert.deepEqual(totals(sources.questie), [1, 2]);
});

test('sources built from one another count once: two readings of one site agreeing settle nothing, two origins do', async () => {
  const one = await of([
    row('wowhead-list', 'quest', 1, { level: 5 }),
    row('wowhead-tooltip', 'quest', 1, { level: 5 }),
    row('foreverdb', 'quest', 1, { level: 6 }),
  ]);
  assert.equal(one.sources.foreverdb.fields['quest.level'].agreement, undefined);
  const two = await of([
    row('wowhead-list', 'quest', 1, { level: 5 }),
    row('questie', 'quest', 1, { level: 5 }),
    row('foreverdb', 'quest', 1, { level: 6 }),
  ]);
  assert.deepEqual(two.sources.foreverdb.fields['quest.level'].agreement, [0, 1]);
});

test("ForeverDB's places are the quest database's, so the two agreeing do not outvote a page", async () => {
  const { sources } = await of([
    row('foreverdb', 'npc', 1, { spawns: at(1411, 10, 10) }),
    row('questie', 'npc', 1, { spawns: at(1411, 10, 10) }),
    row('wowhead-page', 'npc', 1, { spawns: at(1411, 60, 60) }),
  ]);
  assert.equal(sources['wowhead-page'].fields['npc.place'].agreement, undefined);
});

test('a place is right within 3 map percent of one seen, and wrong by map or on the map', async () => {
  const { sources } = await of([
    row('saves', 'npc', 1, { extra: { seen: { at: at(1411, 50, 50) } } }),
    row('questie', 'npc', 1, { spawns: at(1411, 52, 51) }),
    row('wowhead-page', 'npc', 1, { spawns: at(1412, 50, 50) }),
    row('foreverdb', 'npc', 1, { spawns: at(1411, 70, 50) }),
  ]);
  assert.deepEqual(sources.questie.fields['npc.place'].game, [1, 1]);
  assert.deepEqual(Object.keys(sources['wowhead-page'].fields['npc.place'].wrong), [
    'on another map',
  ]);
  assert.deepEqual(Object.keys(sources.foreverdb.fields['npc.place'].wrong), [
    'elsewhere on the map',
  ]);
});

test('a giver is right when it is one of those seen; seen levels must lie in the claimed span', async () => {
  const { sources } = await of([
    row('eglink', 'quest', 1, {
      starts: [
        { kind: 'npc', id: 7 },
        { kind: 'npc', id: 8 },
      ],
    }),
    row('questie', 'quest', 1, { starts: [{ kind: 'npc', id: 8 }] }),
    row('rxp', 'quest', 1, { starts: [{ kind: 'npc', id: 9 }] }),
    row('saves', 'npc', 1, { extra: { seen: { levels: [9, 11] } } }),
    row('questie', 'npc', 1, { minLevel: 9, level: 10 }),
    row('wowhead-list', 'npc', 1, { minLevel: 9, level: 11 }),
  ]);
  assert.deepEqual(sources.questie.fields['quest.giver'].game, [1, 1]);
  assert.deepEqual(sources.rxp.fields['quest.giver'].game, [0, 1]);
  assert.deepEqual(sources.questie.fields['npc.level'].wrong, {
    'too low': { count: 1, ids: [1] },
  });
  assert.deepEqual(sources['wowhead-list'].fields['npc.level'].game, [1, 1]);
});

const AUTHORITY = validateAuthority({
  version: 1,
  types: { '*': { '*': { order: ['foreverdb', ['questie', 'rxp']] } } },
});

test('a lower source speaks against the ranking once it wins enough duels and enough of them', async () => {
  const rows = (n, level) =>
    Array.from({ length: n }, (_, i) => i).flatMap((i) => [
      row('client-cache', 'quest', 100 * level + i, { level }),
      row('foreverdb', 'quest', 100 * level + i, { level: 9 }),
      row('questie', 'quest', 100 * level + i, { level: 5 }),
    ]);
  const clear = await of(rows(CLEAR.wins, 5));
  assert.deepEqual(againstRanking(clear.duels, AUTHORITY), [
    {
      field: 'quest.level',
      upper: 'foreverdb',
      lower: 'questie',
      wins: CLEAR.wins,
      of: CLEAR.wins,
    },
  ]);
  assert.match(
    formatAgainst(clear.duels, AUTHORITY)[1],
    /questie is right in 20 of 20 disagreements with foreverdb/,
  );
  const few = await of(rows(CLEAR.wins - 1, 5));
  const split = await of([...rows(CLEAR.wins, 5), ...rows(CLEAR.wins, 9)]);
  for (const { duels } of [few, split])
    assert.deepEqual(formatAgainst(duels, AUTHORITY)[1], '  nothing');
});

for (const [copy, original] of [
  ['dungeon-journal', 'wowhead-list'],
  ['wowhead-page', 'wowhead-tooltip'],
]) {
  test(`${copy} repeats ${original}: the two agreeing settle nothing, one of them and another do`, async () => {
    const told = async (a, b) =>
      (
        await of([
          row(a, 'quest', 1, { faction: 'H' }),
          row(b, 'quest', 1, { faction: 'H' }),
          row('foreverdb', 'quest', 1, { faction: 'A' }),
        ])
      ).sources.foreverdb.fields['quest.side'];
    assert.equal((await told(copy, original)).agreement, undefined);
    assert.deepEqual((await told(copy, 'questie')).agreement, [0, 1]);
  });
}

test('spoken is built from the open player data, so that data does not judge it right', async () => {
  const ends = [{ kind: 'npc', id: 7 }];
  const { sources } = await of([
    row('eglink', 'quest', 1, { ends }),
    row('spoken', 'quest', 1, { ends }),
    row('questie', 'quest', 1, { ends }),
  ]);
  assert.equal(sources.spoken.fields['quest.ender'].game, undefined);
  assert.deepEqual(sources.questie.fields['quest.ender'].game, [1, 1]);
});

test('a giver players did not see is not wrong when another source lists him beside the one they saw', async () => {
  const trainers = (...ids) => ({ starts: ids.map((id) => ({ kind: 'npc', id })) });
  const rows = [
    row('eglink', 'quest', 1505, trainers(3169)),
    row('rxp', 'quest', 1505, trainers(3063)),
  ];
  const { sources } = await of([
    ...rows,
    row('questie', 'quest', 1505, trainers(3041, 3063, 3169)),
  ]);
  assert.equal(sources.rxp.fields['quest.giver'].game, undefined);
  assert.deepEqual((await of(rows)).sources.rxp.fields['quest.giver'].game, [0, 1]);
});

test('a damaged line is left out and named; every other line and source still counts', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'tauracle-accuracy-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const quests = (level) => ({ quest: [1, 2].map((id) => ({ id, fields: { level } })) });
  writeSource(root, 'client-cache', quests(5));
  writeSource(root, 'questie', quests(5));
  writeSource(root, 'rxp', quests(6));
  appendFileSync(join(root, 'out', 'questie', 'quest.jsonl'), '{"id":3,"fie');
  const result = await runAccuracy({ root });
  assert.deepEqual(totals(result.sources.questie), [2, 2]);
  assert.deepEqual(totals(result.sources.rxp), [0, 2]);
  assert.deepEqual(result.unread, { questie: ['quest.jsonl line 3'] });
  assert.equal(formatAccuracy(result)[0], 'questie could not be read in full: quest.jsonl line 3');
});
