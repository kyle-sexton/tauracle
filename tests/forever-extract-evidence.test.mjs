import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { deflateRawSync } from 'node:zlib';
import * as clientCache from '../tools/forever/extract/client-cache.mjs';
import * as journal from '../tools/forever/extract/dungeon-journal.mjs';
import { guideQuestRecords } from '../tools/forever/extract/rxp.mjs';
import * as saves from '../tools/forever/extract/saves.mjs';
import * as spoken from '../tools/forever/extract/spoken.mjs';

const game = (t, files) => {
  const root = mkdtempSync(join(tmpdir(), 'tauracle-evidence-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const addonsDir = join(root, 'Interface', 'AddOns');
  mkdirSync(addonsDir, { recursive: true });
  for (const [path, body] of Object.entries(files)) {
    mkdirSync(join(root, path, '..'), { recursive: true });
    writeFileSync(join(root, path), body);
  }
  return addonsDir;
};
const plain = (v) => JSON.parse(JSON.stringify(v));

const wdb = (signature, build, rows) => {
  const head = Buffer.alloc(24);
  head.write(signature, 0, 'latin1');
  head.writeUInt32LE(build, 4);
  return Buffer.concat([
    head,
    ...rows.map(([id, data]) => {
      const h = Buffer.alloc(8);
      h.writeUInt32LE(id, 0);
      h.writeUInt32LE(data.length, 4);
      return Buffer.concat([h, data]);
    }),
    Buffer.alloc(8),
  ]);
};
const questRow = (level, minLevel) => {
  const b = Buffer.alloc(40);
  b.writeInt32LE(level, 8);
  b.writeInt32LE(minLevel, 16);
  return b;
};
const named = (offset, name) =>
  Buffer.concat([Buffer.alloc(offset), Buffer.from(`${name}\0`, 'utf8'), Buffer.alloc(4)]);

test("the client's cache files give quest levels and NPC and object names, up to the end marker", async (t) => {
  const addonsDir = game(t, {
    'Cache/WDB/enUS/questcache.wdb': wdb('TSQW', 71309, [
      [25, questRow(22, 18)],
      [7, questRow(3, 1)],
    ]),
    'Cache/WDB/enUS/creaturecache.wdb': wdb('BOMW', 71346, [[46, named(14, 'Murloc Forager')]]),
    'Cache/WDB/enUS/gameobjectcache.wdb': wdb('BOGW', 71309, [[55, named(8, 'Kiosque à bière')]]),
  });
  assert.deepEqual(plain(await clientCache.extract(addonsDir)), {
    build: '71346',
    byType: {
      quest: [
        { id: 7, fields: { level: 3, minLevel: 1 } },
        { id: 25, fields: { level: 22, minLevel: 18 } },
      ],
      npc: [{ id: 46, fields: { name: 'Murloc Forager' } }],
      object: [{ id: 55, fields: { name: 'Kiosque à bière' } }],
    },
  });
});

test('a cache file of another kind is refused, and no cache folder gives nothing', async (t) => {
  assert.throws(() => clientCache.wdbRecords(wdb('BOMW', 1, []), 'TSQW'), { code: 'BAD_WDB' });
  assert.deepEqual(await clientCache.extract(game(t, {})), { build: null, byType: {} });
});

const ALPHABET = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789()';
function printable(bytes) {
  let out = '',
    acc = 0,
    bits = 0;
  for (const b of bytes) {
    acc |= b << bits;
    bits += 8;
    while (bits >= 6) {
      out += ALPHABET[acc & 63];
      acc >>>= 6;
      bits -= 6;
    }
  }
  return bits ? out + ALPHABET[acc & 63] : out;
}
function cbor(v) {
  const head = (major, n) =>
    n < 24
      ? Buffer.from([(major << 5) | n])
      : Buffer.from([(major << 5) | 26, n >>> 24, (n >>> 16) & 255, (n >>> 8) & 255, n & 255]);
  if (Number.isInteger(v)) return head(0, v);
  if (typeof v === 'number') {
    const b = Buffer.alloc(9);
    b[0] = 0xfb;
    b.writeDoubleBE(v, 1);
    return b;
  }
  if (typeof v === 'string') return Buffer.concat([head(3, Buffer.byteLength(v)), Buffer.from(v)]);
  if (Array.isArray(v)) return Buffer.concat([head(4, v.length), ...v.map(cbor)]);
  return Buffer.concat([
    head(5, Object.keys(v).length),
    ...Object.entries(v).flatMap(([k, x]) => [cbor(k), cbor(x)]),
  ]);
}
const SESSION = {
  buildInfo: ['1.60.1', '70959'],
  events: [
    { e: 'QUEST_DETAIL', t: 1, a: [] },
    { e: 'QUEST_COMPLETE', t: 5, a: [] },
    { e: 'QUEST_TURNED_IN', t: 6, a: [788, 210] },
    { e: 'BAG_UPDATE', t: 7, a: [] },
  ],
  functions: {
    UnitGUID: {
      npc: [
        { t: 0, v: 'Creature-0-1-1-1-3143-0000' },
        { t: 4, v: 'GameObject-0-1-1-1-55-0000' },
      ],
      target: [
        { t: 2, v: 'Creature-0-1-1-1-3098-0000' },
        { t: 3, v: 'Player-1-0001' },
      ],
    },
    UnitLevel: {
      target: [
        { t: 2, v: 3 },
        { t: 3, v: 60 },
      ],
      player: [{ t: 0, v: 4 }],
    },
    GetQuestID: [{ t: 0, v: 788 }],
    'C_Map.GetBestMapForUnit': { player: [{ t: 0, v: 1411 }] },
    'C_Map.GetPlayerMapPosition': { player: [{ t: 0, v: { x: 0.421, y: 0.684 } }] },
  },
};

test('a recorded session names who gave and took a quest, where the player stood, its experience and the levels seen', async (t) => {
  const encoded = printable(deflateRawSync(cbor(SESSION)));
  const addonsDir = game(t, {
    'WTF/Account/ACC/SavedVariables/QuestieTrace.lua': `QuestieTraceDB = { { ["encoded"] = "${encoded}" } }`,
    'WTF/Account/ACC/SavedVariables/SpokenContributions.lua': `X = { ${[
      ['790', 'accept', '3287 Hana', 'creature'],
      ['901', 'progress', '4141 Control Console', 'gameobject'],
      ['98424', 'accept', '281031 Plans', 'item'],
      ['5', 'accept', '9 Nobody', null],
    ]
      .map(
        ([quest, event, npc, kind]) =>
          `{ ["envelope"] = "!SPOKEN1 quests\\naddon=SpokenQuests/3.8.3\\nquest=${quest}\\nevent=${event}\\nnpc=${npc}${kind ? `\\nkind=${kind}` : ''}\\ntext=A \\"quoted\\" quest=1" }`,
      )
      .join(', ')}, { ["envelope"] = "!SPOKEN1 quests\\nnpc=9 Nobody\\nkind=creature" } }`,
    'WTF/Account/ACC/SavedVariables/Other.lua': 'X = { ["key"] = "q:1:accept:1" }',
  });
  const at = [{ uiMapId: 1411, x: 42.1, y: 68.4 }];
  assert.deepEqual(await saves.extract(addonsDir), {
    build: '70959',
    byType: {
      quest: [
        {
          id: 788,
          fields: {
            extra: {
              seen: {
                starts: [{ kind: 'npc', id: 3143 }],
                ends: [{ kind: 'object', id: 55 }],
                xp: [210],
              },
            },
          },
        },
        { id: 790, fields: { extra: { seen: { starts: [{ kind: 'npc', id: 3287 }] } } } },
        { id: 901, fields: { extra: { seen: { ends: [{ kind: 'object', id: 4141 }] } } } },
        { id: 98424, fields: { extra: { seen: { starts: [{ kind: 'item', id: 281031 }] } } } },
      ],
      npc: [
        { id: 3098, fields: { extra: { seen: { levels: [3] } } } },
        { id: 3143, fields: { extra: { seen: { at } } } },
      ],
      object: [{ id: 55, fields: { extra: { seen: { at } } } }],
    },
  });
});

test('a race mask is a side: Horde, Alliance, both, or none it names', () => {
  assert.deepEqual(
    [0xb2, 0x4d, 0x4d + 0xb2, 32, 4294967373, 8589934770, 1 << 9].map((m) => spoken.sideOfRaces(m)),
    ['H', 'A', 'AH', 'H', 'A', 'H', undefined],
  );
});

test("the compendium's quests become records with side, ender and the quest before", async (t) => {
  const addonsDir = game(t, {
    'Interface/AddOns/Spoken_Quests/Spoken_Quests.toc': '## Version: 3.13.2\n',
    'Interface/AddOns/Spoken_Quests/Data/Compendium.lua':
      'SpokenQuestsCompendium = { quests = { [26] = { "Lessons Anew", races = 32, classes = 1024, prev = 5921, ender = 12042 }, [960] = { "Onu", enderObject = 77 } } }',
  });
  assert.deepEqual(plain(await spoken.extract(addonsDir)), {
    build: '3.13.2',
    byType: {
      quest: [
        {
          id: 26,
          fields: {
            name: 'Lessons Anew',
            faction: 'H',
            classes: 1024,
            ends: [{ kind: 'npc', id: 12042 }],
            extra: { previous: 5921 },
          },
        },
        { id: 960, fields: { name: 'Onu', ends: [{ kind: 'object', id: 77 }], extra: {} } },
      ],
    },
  });
  await assert.rejects(
    spoken.extract(
      game(t, {
        'Interface/AddOns/Spoken_Quests/Data/Compendium.lua': 'SpokenQuestsCompendium = {}',
      }),
    ),
    { code: 'SPOKEN_SHAPE' },
  );
});

test("the dungeon journal's quests keep id, name, levels, side and start place, never its text", async (t) => {
  const addonsDir = game(t, {
    'Interface/AddOns/ForeverDungeonJournal/ForeverDungeonJournal.toc': '## Version: 3.0.2\n',
    'Interface/AddOns/ForeverDungeonJournal/Data/Dungeons.lua':
      'local _, ns = ...\nlocal C = ns.Constants\nns.DB = { { name = C.RFC, quests = { { id = 5723, name = "Testing an Enemy", level = 15, requires = 9, faction = "Horde", objective = "Kill things." }, { name = "no id" } } } }',
    'Interface/AddOns/ForeverDungeonJournal/Data/QuestMaps.lua':
      'local _, ns = ...\nns.QUEST_START_MAPS = { [5723] = { mapID = 1456, x = 0.7, y = 0.295 }, [9] = { mapID = 0, x = 1, y = 1 } }',
  });
  assert.deepEqual(plain(await journal.extract(addonsDir)), {
    build: '3.0.2',
    byType: {
      quest: [
        {
          id: 5723,
          fields: {
            name: 'Testing an Enemy',
            level: 15,
            minLevel: 9,
            faction: 'H',
            extra: { startAt: [{ uiMapId: 1456, x: 70, y: 29.5 }] },
          },
        },
      ],
    },
  });
});

test('addons that are not installed give nothing', async (t) => {
  const addonsDir = game(t, {});
  for (const source of [spoken, journal, saves])
    assert.deepEqual(await source.extract(addonsDir), { build: null, byType: {} });
});

const step = (elements, zx, extra = {}) => ({
  elements,
  point: zx === undefined ? { x: 1, y: 2 } : { uiMapId: 1411, zx, zy: 0.5 },
  ...extra,
});
const accept = (questId) => ({ kind: 'accept', questId });
const turnin = (questId) => ({ kind: 'turnin', questId });
const target = (name) => ({ kind: 'target', name });

test('a guide step that takes a quest from one target at one place names its giver and where he stands', () => {
  const names = new Map([
    ['Gornek', [3143]],
    ['Zureetha', [3145, 99]],
  ]);
  const records = guideQuestRecords(
    [
      {
        steps: [
          step([accept(4641), target('Gornek')], 0.43),
          step([accept(4641), target('Gornek')], 0.435),
          step([turnin(4641), accept(788), target('Zureetha')], 0.42),
          step([turnin(788)]),
          step([accept(0), target('Gornek')], 0.43),
        ],
      },
    ],
    names,
  );
  assert.deepEqual(records, [
    {
      id: 4641,
      fields: {
        starts: [{ kind: 'npc', id: 3143 }],
        extra: {
          startAt: [{ uiMapId: 1411, x: 43, y: 50 }],
          endAt: [{ uiMapId: 1411, x: 42, y: 50 }],
          endNames: ['Zureetha'],
        },
      },
    },
    {
      id: 788,
      fields: { extra: { startAt: [{ uiMapId: 1411, x: 42, y: 50 }], startNames: ['Zureetha'] } },
    },
  ]);
});

test('a guide step with two targets or several places says nothing about one giver', () => {
  assert.deepEqual(
    guideQuestRecords(
      [
        {
          steps: [
            step([accept(1), target('A'), target('B')], 0.4),
            step([accept(2), target('A')], 0.4, { points: [{}, {}] }),
          ],
        },
      ],
      new Map([['A', [1]]]),
    ),
    [],
  );
});

test('a step to click a poster names no giver, though it targets the man beside it', () => {
  const names = new Map([['Deputy Rainer', [963]]]);
  const poster = step([accept(176), target('Deputy Rainer')], 0.25, {
    text: 'Click the Wanted Poster',
  });
  const man = step([accept(11), target('Deputy Rainer')], 0.24, { text: 'Talk to Deputy Rainer' });
  const records = guideQuestRecords([{ steps: [poster, man] }], names);
  assert.deepEqual(
    records.map((r) => [r.id, r.fields.starts]),
    [
      [176, undefined],
      [11, [{ kind: 'npc', id: 963 }]],
    ],
  );
});

test("an older guide's giver counts only for a quest no standard guide hands out", () => {
  const names = new Map([
    ['Sentinel Arynia', [3519]],
    ['Fandral', [3516]],
  ]);
  const old = {
    variant: 'survival',
    steps: [step([turnin(937), accept(940), target('Sentinel Arynia')], 0.38)],
  };
  const standard = {
    variant: 'standard',
    steps: [
      step([accept(940)], undefined, { text: 'Go to the Oracle Tree Bark' }),
      step([turnin(940), target('Fandral')], 0.35),
    ],
  };
  const of = (guides) =>
    Object.fromEntries(
      guideQuestRecords(guides, names).map((r) => [
        r.id,
        [r.fields.starts?.[0].id, r.fields.ends?.[0].id],
      ]),
    );
  assert.deepEqual(of([old, standard]), { 937: [undefined, 3519], 940: [undefined, 3516] });
  assert.deepEqual(of([old]), { 937: [undefined, 3519], 940: [3519, undefined] });
});
