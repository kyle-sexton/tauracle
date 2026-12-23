// tools/forever/normalize.mjs: every source's records merged per (type, id) into one store record with the winner per
// field by the precedence table, every disagreement kept as a conflict, byte-identical output for the same input, a
// skipped type when its inputs are unchanged, and JSONL read a line at a time.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  createReadStream,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { mergeEntity, normalize, precedenceFor } from '../tools/forever/normalize.mjs';
import { readJsonl } from '../tools/forever/lib/jsonl.mjs';
import { at, pts, putMapTables } from './redrawn-maps.mjs';

const rec = (source, type, id, fields) => ({ id, type, source, fields, hash: `h-${source}-${id}` });

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-normalize-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

/** Writes data/forever/out/<source>/<type>.jsonl (records as given) and the source's manifest. */
function writeSource(root, source, type, records, manifestType = {}) {
  const dir = join(root, 'out', source);
  mkdirSync(dir, { recursive: true });
  writeFileSync(
    join(dir, `${type}.jsonl`),
    `${records.map((r) => JSON.stringify(r)).join('\n')}\n`,
  );
  const path = join(dir, 'manifest.json');
  let manifest = { source, types: {} };
  try {
    manifest = JSON.parse(readFileSync(path, 'utf8'));
  } catch {
    manifest = { source, types: {} };
  }
  manifest.types[type] = manifestType;
  writeFileSync(path, JSON.stringify(manifest));
}

const storeLines = (root, type) =>
  readFileSync(join(root, 'store', `${type}.jsonl`), 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));

/** The item and npc sources the precedence tests read: each field's winner is named in the test. */
function itemWorld(root) {
  writeSource(
    root,
    'db2',
    'item',
    [
      rec('db2', 'item', 25, {
        name: 'Worn Shortsword',
        quality: 1,
        slot: 21,
        extra: { sellPrice: 7 },
      }),
      rec('db2', 'item', 40, { class: 4, slot: 4 }),
    ],
    { expected: 2, collected: 2, hiddenInClient: 1 },
  );
  writeSource(
    root,
    'wowhead-list',
    'item',
    [
      rec('wowhead-list', 'item', 25, {
        name: 'Worn Shortsword',
        quality: 1,
        slot: 21,
        envChange: 'unchanged',
      }),
      rec('wowhead-list', 'item', 90, { name: 'Server Only Blade', quality: 2, envChange: 'new' }),
    ],
    { expected: 2, collected: 2 },
  );
  writeSource(
    root,
    'wowhead-tooltip',
    'item',
    [
      rec('wowhead-tooltip', 'item', 25, {
        name: 'Worn Short Sword',
        slot: 'Main Hand',
        stats: { stamina: 1 },
        extra: { sellPrice: 7 },
      }),
      rec('wowhead-tooltip', 'item', 90, { name: 'Server Only Blade', quality: 3 }),
    ],
    { expected: 2, collected: 2 },
  );
  writeSource(
    root,
    'wowhead-page',
    'item',
    [rec('wowhead-page', 'item', 25, { sources: [{ kind: 'vendor', id: 3 }] })],
    { expected: 1, collected: 1 },
  );
}

test('the precedence table (D73): client files, then the game record (first for quests), ForeverDB seen in Forever, Wowhead, then QuestieDB with unseen ForeverDB', () => {
  assert.deepEqual(precedenceFor('item', 'name'), [
    'db2',
    'client-cache',
    'observed',
    'foreverdb',
    'wowhead-page',
    'wowhead-tooltip',
    'wowhead-list',
    'questie',
    'rxp',
    'whatstraining',
    'gatherlite',
    'pawn',
    'nextstep',
    'foreverdb-unseen',
    'eglink',
    'spoken',
    'dungeon-journal',
  ]);
  assert.deepEqual(precedenceFor('quest', 'objectives'), [
    'observed',
    'db2',
    'client-cache',
    'foreverdb',
    'wowhead-page',
    'wowhead-tooltip',
    'wowhead-list',
    'questie',
    'rxp',
    'whatstraining',
    'gatherlite',
    'pawn',
    'nextstep',
    'foreverdb-unseen',
    'eglink',
    'spoken',
    'dungeon-journal',
  ]);
});

test("what the server told players' clients ranks above ForeverDB for a quest's name and levels, and only fills gaps in who gives it", () => {
  for (const field of ['name', 'level', 'minLevel'])
    assert.deepEqual(
      precedenceFor('quest', field).slice(0, 5),
      ['observed', 'db2', 'client-cache', 'eglink', 'foreverdb'],
      field,
    );
  assert.ok(
    precedenceFor('quest', 'starts').indexOf('eglink') >
      precedenceFor('quest', 'starts').indexOf('questie'),
  );
});

test('each field takes the first source in its precedence that has it; a field one source lacks comes from the next', async (t) => {
  const root = sandbox(t);
  itemWorld(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const [r25, r40, r90] = storeLines(root, 'item');
  assert.deepEqual(r25.fields, {
    name: 'Worn Shortsword',
    quality: 1,
    slot: 21,
    envChange: 'unchanged',
    stats: { stamina: 1 },
    sources: [{ kind: 'vendor', id: 3 }],
    extra: { sellPrice: 7 },
  });
  assert.deepEqual(r25.sources, {
    name: 'db2',
    quality: 'db2',
    slot: 'db2',
    envChange: 'wowhead-list',
    stats: 'wowhead-tooltip',
    sources: 'wowhead-page',
    'extra.sellPrice': 'db2',
  });
  assert.deepEqual([r25.id, r25.type, r40.id, r90.id], [25, 'item', 40, 90]);
  assert.deepEqual(
    r90.fields,
    { name: 'Server Only Blade', envChange: 'new' },
    'tooltip and list share a tier and disagree on quality: no winner',
  );
  assert.deepEqual(r90.unresolved, { quality: { 'wowhead-tooltip': 3, 'wowhead-list': 2 } });
});

test('a disagreement between sources of the same kind of value is a conflict naming every value; a label against a number is not', async (t) => {
  const root = sandbox(t);
  itemWorld(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const [r25, r40, r90] = storeLines(root, 'item');
  assert.deepEqual(r25.conflicts, [
    {
      field: 'name',
      values: {
        db2: 'Worn Shortsword',
        'wowhead-list': 'Worn Shortsword',
        'wowhead-tooltip': 'Worn Short Sword',
      },
    },
  ]);
  assert.deepEqual(r40.conflicts, []);
  assert.deepEqual(r90.conflicts, [
    { field: 'quality', values: { 'wowhead-tooltip': 3, 'wowhead-list': 2 } },
  ]);
});

test("quests: the game's objectives win over Wowhead and QuestieDB; a QuestieDB-only quest still gets a record", async (t) => {
  const root = sandbox(t);
  writeSource(root, 'wowhead-tooltip', 'quest', [
    rec('wowhead-tooltip', 'quest', 30, {
      name: 'Sea Lion',
      objectives: [{ kind: 'text', text: 'Bring the pendant.' }],
    }),
  ]);
  writeSource(root, 'wowhead-list', 'quest', [
    rec('wowhead-list', 'quest', 30, { name: 'Sea Lion', level: 20, minLevel: 15 }),
  ]);
  writeSource(root, 'foreverdb', 'quest', [
    rec('foreverdb', 'quest', 30, { seenInForever: true, level: 21 }),
  ]);
  const observedPath = join(root, 'observed.json');
  writeFileSync(
    observedPath,
    JSON.stringify({
      30: {
        questId: 30,
        objectives: [{ type: 'item', text: 'Pendant of the Sea Lion', numRequired: 1 }],
        poi: { uiMapId: 1421, x: 0.2957, y: 0.293 },
        seenAt: 1,
      },
    }),
  );
  const questsDir = join(root, 'quests');
  mkdirSync(questsDir);
  writeFileSync(
    join(questsDir, '1421.json'),
    JSON.stringify({
      uiMapId: 1421,
      quests: [
        {
          id: 30,
          name: 'The Sea Lion',
          level: 19,
          requiredLevel: 15,
          classes: 0,
          races: 0,
          flags: 8,
          special: 0,
          sort: 3,
          objectives: [{ kind: 'item', id: 5, name: 'Pendant', npcs: [], points: [] }],
          starts: [],
          ends: [],
        },
        {
          id: 31,
          name: 'Questie Only',
          level: 10,
          requiredLevel: 8,
          classes: 0,
          races: 77,
          flags: 0,
          special: 0,
          sort: 3,
          objectives: [],
          starts: [],
          ends: [],
        },
      ],
      npcs: [],
    }),
  );
  await normalize({ inRoot: root, outRoot: root, observedPath, questsDir, log: () => {} });
  const [q30, q31] = storeLines(root, 'quest');
  assert.deepEqual(q30.fields.objectives, [
    { kind: 'item', text: 'Pendant of the Sea Lion', count: 1 },
  ]);
  assert.equal(q30.sources.objectives, 'observed');
  assert.deepEqual(q30.fields.extra.poi, { uiMapId: 1421, x: 29.57, y: 29.3 });
  assert.deepEqual(
    [q30.fields.name, q30.sources.name, q30.fields.level, q30.sources.level],
    ['Sea Lion', 'wowhead-tooltip', 21, 'foreverdb'],
    'ForeverDB seen in Forever outranks Wowhead',
  );
  assert.deepEqual([q30.fields.seenInForever, q30.sources.seenInForever], [true, 'foreverdb']);
  assert.deepEqual(
    q30.conflicts.map((c) => c.field),
    ['level', 'objectives'],
    '"Sea Lion" against "The Sea Lion" differs by a leading article only',
  );
  assert.deepEqual(q30.conflicts.find((c) => c.field === 'level').values, {
    'wowhead-list': 20,
    foreverdb: 21,
    questie: 19,
  });
  assert.deepEqual(q31.fields, {
    name: 'Questie Only',
    level: 10,
    minLevel: 8,
    races: 77,
    objectives: [],
    extra: { flags: 0, special: 0, sort: 3 },
  });
  assert.equal(q31.sources.name, 'questie');
});

test('mergeEntity: a source the table does not list ranks after every listed one', () => {
  const { record } = mergeEntity('npc', 7, {
    stranger: { name: 'B' },
    'wowhead-list': { name: 'A' },
  });
  assert.deepEqual([record.fields.name, record.sources.name], ['A', 'wowhead-list']);
});

test('mergeEntity: a field one source supplies is taken as given, with no conflict', () => {
  const fields = {
    name: 'A',
    spawns: [{ uiMapId: 1411, x: 41.84, y: 6 }],
    extra: {
      loot: [
        { itemId: 25, chance: 1.5 },
        { itemId: 25, chance: 1.5 },
      ],
      note: '',
    },
  };
  const merged = mergeEntity('npc', 7, { 'wowhead-page': fields });
  assert.deepEqual(merged.record, {
    id: 7,
    type: 'npc',
    fields,
    sources: {
      name: 'wowhead-page',
      spawns: 'wowhead-page',
      'extra.loot': 'wowhead-page',
      'extra.note': 'wowhead-page',
    },
    conflicts: [],
  });
  assert.deepEqual([merged.formatOnlyFields, merged.unresolvedFields], [[], []]);
});

test('--force gives the manifest a first run gives', async (t) => {
  const root = sandbox(t);
  itemWorld(root);
  const manifest = join(root, 'store', 'manifest.json');
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const first = readFileSync(manifest, 'utf8');
  await normalize({ inRoot: root, outRoot: root, force: true, log: () => {} });
  assert.equal(readFileSync(manifest, 'utf8'), first);
});

test('the same inputs give byte-identical store files and manifest', async (t) => {
  const root = sandbox(t);
  itemWorld(root);
  const a = join(root, 'a');
  const b = join(root, 'b');
  await normalize({ inRoot: root, outRoot: a, log: () => {} });
  await normalize({ inRoot: root, outRoot: b, log: () => {} });
  for (const file of ['item.jsonl', 'manifest.json'])
    assert.equal(
      readFileSync(join(a, 'store', file), 'utf8'),
      readFileSync(join(b, 'store', file), 'utf8'),
      file,
    );
});

test('a type whose inputs are unchanged is skipped; a changed input or --force merges it again', async (t) => {
  const root = sandbox(t);
  itemWorld(root);
  writeSource(root, 'wowhead-list', 'npc', [
    rec('wowhead-list', 'npc', 3, { name: 'Flesh Eater' }),
  ]);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const itemFile = join(root, 'store', 'item.jsonl');
  writeFileSync(itemFile, 'sentinel\n');
  const lines = [];
  const second = await normalize({ inRoot: root, outRoot: root, log: (l) => lines.push(l) });
  assert.equal(readFileSync(itemFile, 'utf8'), 'sentinel\n', 'the skipped type was not rewritten');
  assert.deepEqual([second.types.item.skipped, second.types.npc.skipped], [true, true]);
  assert.ok(lines.includes('skip item inputs unchanged'), lines.join('\n'));

  writeSource(root, 'wowhead-list', 'npc', [
    rec('wowhead-list', 'npc', 3, { name: 'Flesh Eater' }),
    rec('wowhead-list', 'npc', 6, { name: 'Kobold Vermin' }),
  ]);
  const third = await normalize({ inRoot: root, outRoot: root, log: () => {} });
  assert.deepEqual([third.types.item.skipped, third.types.npc.skipped], [true, false]);
  assert.equal(storeLines(root, 'npc').length, 2);

  const forced = await normalize({ inRoot: root, outRoot: root, force: true, log: () => {} });
  assert.equal(forced.types.item.skipped, false);
  assert.equal(storeLines(root, 'item').length, 3);
});

test('an input out of id order stops its type with UNSORTED', async (t) => {
  const root = sandbox(t);
  writeSource(root, 'db2', 'spell', [
    rec('db2', 'spell', 5, { name: 'B' }),
    rec('db2', 'spell', 4, { name: 'A' }),
  ]);
  await assert.rejects(normalize({ inRoot: root, outRoot: root, log: () => {} }), {
    code: 'UNSORTED',
  });
});

test('readJsonl yields the first record of a 50k-line file before the file is read whole', async (t) => {
  const root = sandbox(t);
  const path = join(root, 'big.jsonl');
  const line = (id) =>
    JSON.stringify(rec('db2', 'spell', id, { name: `Spell ${id} ${'x'.repeat(40)}` }));
  writeFileSync(path, `${Array.from({ length: 50000 }, (_, i) => line(i + 1)).join('\n')}\n`);
  const size = statSync(path).size;
  const stream = createReadStream(path, { encoding: 'utf8', highWaterMark: 64 * 1024 });
  let first = null;
  let count = 0;
  for await (const r of readJsonl(stream)) {
    if (!first) {
      first = r;
      assert.ok(
        stream.bytesRead < size / 4,
        `read ${stream.bytesRead} of ${size} bytes before the first record`,
      );
    }
    count += 1;
  }
  assert.deepEqual([first.id, count], [1, 50000]);
});

test('50k-line inputs from two sources merge into 50k store records in id order', async (t) => {
  const root = sandbox(t);
  const ids = Array.from({ length: 50000 }, (_, i) => i + 1);
  writeSource(
    root,
    'db2',
    'spell',
    ids.map((id) => rec('db2', 'spell', id, { name: `Spell ${id}` })),
  );
  writeSource(
    root,
    'wowhead-list',
    'spell',
    ids
      .filter((id) => id % 2 === 0)
      .map((id) => rec('wowhead-list', 'spell', id, { name: `Spell ${id}`, level: 1 })),
  );
  const result = await normalize({ inRoot: root, outRoot: root, log: () => {} });
  assert.equal(result.types.spell.collected, 50000);
  const text = readFileSync(join(root, 'store', 'spell.jsonl'), 'utf8')
    .trim()
    .split('\n');
  assert.deepEqual(
    [text.length, JSON.parse(text[0]).id, JSON.parse(text[49999]).id],
    [50000, 1, 50000],
  );
  assert.deepEqual(result.types.spell.bySource, { db2: 50000, 'wowhead-list': 25000 });
});

test("normalizing puts every source's old-map spawns on the maps the client's tables draw, again when another thing's place changes", async (t) => {
  const root = sandbox(t);
  const rawCacheRoot = join(root, 'raw');
  putMapTables(root, rawCacheRoot);
  const source = (name, type, id, fields) =>
    writeSource(root, name, type, [rec(name, type, id, fields)]);
  source('wowhead-tooltip', 'npc', 16116, { spawns: [at(81.4, 58.2)] });
  source('saves', 'npc', 16116, { extra: { seen: { at: [at(71.7, 48.69)] } } });
  const chest = pts('16.4,76.2 17,77.4 17,76.4');
  source('wowhead-page', 'object', 5, { spawns: chest });
  const spawns = async (type) => {
    await normalize({ inRoot: root, rawCacheRoot, log: () => {} });
    return JSON.parse(readFileSync(join(root, 'store', `${type}.jsonl`), 'utf8')).fields.spawns;
  };
  assert.deepEqual(await spawns('npc'), [at(71.7, 48.69)]);
  assert.deepEqual(await spawns('object'), chest, 'nothing else is known there');
  source('saves', 'npc', 16116, {
    extra: { seen: { at: [at(71.7, 48.69), ...pts('13.11,64.83 13.65,65.91 13.65,65.01')] } },
  });
  assert.deepEqual(await spawns('object'), pts('13.11,64.83 13.65,65.91 13.65,65.01'));
});
