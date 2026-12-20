// Parsers of tools/consensus.mjs over trimmed real pages (tests/fixtures/consensus). Expected values are read off the
// fixture text by hand or come from .work/tauracle/research-forever-sources.md (quest 30's Endurance half: Strange
// Lockbox 177844 and 177790; 177844 in Silverpine Forest, uiMapId 1421, at 29.6,29.4).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  NotFoundError,
  ParseError,
  areaMap,
  itemSources,
  parseForeverDb,
  parseListviews,
  parseMapperData,
  parseQuestPage,
  parseTooltip,
} from '../tools/consensus.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'consensus');
/** A fixture's text without its licence line. */
const fixture = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');
const areas = areaMap(fixture('questie-zones.lua'));

test('areaMap reads QuestieDB area id -> uiMapId rows', () => {
  assert.deepEqual(
    [...areas],
    [
      [12, 1429],
      [130, 1421],
      [493, 1450],
    ],
  );
});

test('the tooltip JSON gives the name, objective text and requirement names, with counts where it prints them', () => {
  const t30 = parseTooltip(fixture('wowhead-tooltip-30.txt'));
  assert.equal(t30.name, 'Trial of the Sea Lion');
  assert.match(
    t30.text,
    /^Find the Half Pendant of Aquatic Agility and the Half Pendant of Aquatic Endurance\./,
  );
  assert.deepEqual(t30.requirements, [
    { name: 'Pendant of the Sea Lion', count: null },
    { name: 'Half Pendant of Aquatic Agility', count: null },
    { name: 'Half Pendant of Aquatic Endurance', count: null },
  ]);
  assert.match(t30.hash, /^[0-9a-f]{16}$/);
  assert.deepEqual(parseTooltip(fixture('wowhead-tooltip-33.txt')).requirements, [
    { name: 'Tough Wolf Meat', count: 8 },
  ]);
});

test('the tooltip hash changes with the requirement text and not with markup alone', () => {
  const raw = fixture('wowhead-tooltip-33.txt');
  const base = parseTooltip(raw).hash;
  assert.equal(parseTooltip(raw.replace('<br /><br />', '<br/><br/>')).hash, base);
  assert.notEqual(
    parseTooltip(raw.replace('Tough Wolf Meat x 8', 'Tough Wolf Meat x 6')).hash,
    base,
  );
});

const NOT_FOUND = '{"error":"Entity not found"}';
for (const [name, text, error] of [
  ['Entity not found: Wowhead has no such quest', NOT_FOUND, NotFoundError],
  [
    'Entity not found in a Firecrawl markdown json fence (the cached tooltip of quest 2358, 2026-12-05)',
    `\`\`\`json\n${NOT_FOUND}\n\`\`\``,
    NotFoundError,
  ],
  ['a challenge page', '<html>challenge</html>', ParseError],
  ['JSON of another shape', '{"error":"rate limited"}', ParseError],
]) {
  test(`a tooltip that is ${name}: ${error.name}`, () => {
    assert.throws(
      () => parseTooltip(text),
      (e) => e.constructor === error,
    );
  });
}

test('quest 30 page: three item objectives of 1 each, start Tajarri and end Dendrite Starblaze with their Moonglade spots', () => {
  const q = parseQuestPage(fixture('wowhead-quest-30.html'), areas);
  assert.equal(q.id, 30);
  assert.equal(q.name, 'Trial of the Sea Lion');
  assert.deepEqual(q.objectives, [
    { kind: 'item', id: 15885, name: 'Pendant of the Sea Lion', count: 1 },
    { kind: 'item', id: 15883, name: 'Half Pendant of Aquatic Agility', count: 1 },
    { kind: 'item', id: 15882, name: 'Half Pendant of Aquatic Endurance', count: 1 },
  ]);
  assert.deepEqual(q.start, {
    kind: 'npc',
    id: 11799,
    name: 'Tajarri',
    points: [
      { uiMapId: 1450, x: 0.364, y: 0.402 },
      { uiMapId: 1450, x: 0.364, y: 0.406 },
      { uiMapId: 1450, x: 0.366, y: 0.402 },
      { uiMapId: 1450, x: 0.366, y: 0.406 },
    ],
  });
  assert.deepEqual(q.end, {
    kind: 'npc',
    id: 11802,
    name: 'Dendrite Starblaze',
    points: [
      { uiMapId: 1450, x: 0.562, y: 0.304 },
      { uiMapId: 1450, x: 0.562, y: 0.306 },
    ],
  });
  assert.deepEqual(q.sources, [], 'the map marks no objective spots for quest 30 ("missing":3)');
});

test('quest 33 page (Alliance, no class): Tough Wolf Meat x8, Eagan Peltskinner both ends, wolf spots per objective item', () => {
  const q = parseQuestPage(fixture('wowhead-quest-33.html'), areas);
  assert.deepEqual(q.objectives, [{ kind: 'item', id: 750, name: 'Tough Wolf Meat', count: 8 }]);
  assert.deepEqual(q.start, {
    kind: 'npc',
    id: 196,
    name: 'Eagan Peltskinner',
    points: [{ uiMapId: 1429, x: 0.488, y: 0.402 }],
  });
  assert.deepEqual(q.end, q.start);
  assert.deepEqual(
    q.sources.map((s) => [s.kind, s.id, s.name, s.item, s.points.length]),
    [
      ['npc', 69, 'Timber Wolf', 'Tough Wolf Meat', 46],
      ['npc', 299, 'Young Wolf', 'Tough Wolf Meat', 27],
    ],
  );
  assert.deepEqual(q.sources[1].points[0], { uiMapId: 1429, x: 0.441, y: 0.613 });
});

test('the start and end NPC ids come from the infobox when the map has no point for them', () => {
  const html = fixture('wowhead-quest-33.html').replace(/var myMapper = new Mapper\(.*\);/, '');
  const q = parseQuestPage(html, areas);
  assert.deepEqual(q.start, { kind: 'npc', id: 196, name: 'Eagan Peltskinner', points: [] });
});

test('a page that is not a quest page (a challenge, an error page) is a parse failure', () => {
  assert.throws(
    () => parseQuestPage('<html><title>Just a moment</title></html>', areas),
    /quest page/,
  );
});

test('g_mapperData of an object page: Strange Lockbox 177844 in Silverpine Forest at 29.6,29.4 and 29.6,29.5', () => {
  assert.deepEqual(parseMapperData(fixture('wowhead-object-177844.html')), [
    { uiMapId: 1421, x: 0.296, y: 0.294 },
    { uiMapId: 1421, x: 0.296, y: 0.295 },
  ]);
});

test('g_mapperData of an NPC page: Young Wolf 299, 27 spawns in Elwynn Forest', () => {
  const points = parseMapperData(fixture('wowhead-npc-299.html'));
  assert.equal(points.length, 27);
  assert.ok(points.every((p) => p.uiMapId === 1429));
  assert.deepEqual(points.at(-1), { uiMapId: 1429, x: 0.508, y: 0.444 });
});

for (const [name, html] of [
  ['an empty g_mapperData', 'var g_mapperData = {};'],
  [
    'an NPC page with no g_mapperData (npc=10541, "The location of this NPC is unknown")',
    '<script>$.extend(g_npcs[10541], {"displayName":"Krakle\'s Thermometer","id":10541});</script>',
  ],
  [
    'an object page with no g_mapperData (object=102984, location unknown)',
    '<script>$.extend(g_objects[102984], {"displayName":"Bink\'s Toolbox","id":102984});</script>',
  ],
]) {
  test(`g_mapperData: ${name} is no spawns`, () => {
    assert.deepEqual(parseMapperData(html), []);
  });
}

for (const [name, html] of [
  ['a page that is no NPC or object page', '<html><title>Just a moment</title></html>'],
  ['an empty page', '<html></html>'],
]) {
  test(`g_mapperData: ${name} is a parse failure`, () => {
    assert.throws(
      () => parseMapperData(html),
      (e) => e instanceof ParseError,
    );
  });
}

test('Listview JSON is read per id, whatever the order of id and data in the call', () => {
  const views = parseListviews(fixture('wowhead-item-15882.html'));
  assert.deepEqual(Object.keys(views).sort(), ['contained-in-object', 'objective-of']);
  assert.deepEqual(
    views['objective-of'].map((r) => r.id),
    [30, 272],
  );
  const inline = parseListviews(
    'new Listview({template: \'item\', id: \'contains\', data:[{"id":15882,"name":"x]"}]});',
  );
  assert.deepEqual(inline.contains, [{ id: 15882, name: 'x]' }]);
});

test('item sources: the two Strange Lockboxes hold the Endurance half', () => {
  assert.deepEqual(itemSources(fixture('wowhead-item-15882.html')), [
    { kind: 'object', id: 177790, name: 'Strange Lockbox' },
    { kind: 'object', id: 177844, name: 'Strange Lockbox' },
  ]);
});

test('item sources drop rows under one drop in a hundred and rows with no sample (TEST WOLF, -1/0)', () => {
  assert.deepEqual(
    itemSources(fixture('wowhead-item-750.html')).map((s) => `${s.kind}:${s.id}`),
    ['npc:69', 'npc:299', 'npc:704', 'npc:705'],
  );
});

test('ForeverDB: documented starts/ends read defensively, the seen-in-Forever flag only when the record states it', () => {
  const seen = parseForeverDb(
    JSON.stringify({
      data: {
        id: 30,
        seenInForever: true,
        players: 12,
        starts: [{ type: 'npc', id: 11799, uiMapId: 1450, x: 36.4, y: 40.2 }],
        ends: [{ type: 'npc', id: 11802 }],
      },
    }),
  );
  assert.deepEqual(seen, {
    seen: true,
    start: { kind: 'npc', id: 11799, points: [{ uiMapId: 1450, x: 0.364, y: 0.402 }] },
    end: { kind: 'npc', id: 11802, points: [] },
  });
  const classic = parseForeverDb(
    JSON.stringify({ source: 'Classic data (CMaNGOS), not confirmed', starts: [{ npc: 1 }] }),
  );
  assert.equal(classic.seen, false);
  assert.equal(classic.start, null, 'an entry with no id field it knows is no data');
  assert.deepEqual(parseForeverDb(JSON.stringify({ whatever: 1 })), {
    seen: null,
    start: null,
    end: null,
  });
  assert.throws(() => parseForeverDb('<html>'), /ForeverDB/);
});

test('ForeverDB: the list row shape, one start or end object with its spot under location, an item start kept as an item', () => {
  const row = {
    id: 9001,
    side: 'h',
    knownInForever: true,
    source: 'forever',
    starts: { type: 'item', id: 90011, location: null, source: 'Classic data (CMaNGOS)' },
    ends: {
      type: 'npc',
      id: 90012,
      location: {
        uiMapId: 1440,
        zone: 'Ashenvale',
        x: 73.7,
        y: 61.5,
        source: 'seen in WoW Forever',
      },
    },
  };
  assert.deepEqual(parseForeverDb(JSON.stringify({ data: row })), {
    seen: true,
    start: { kind: 'item', id: 90011, points: [] },
    end: { kind: 'npc', id: 90012, points: [{ uiMapId: 1440, x: 0.737, y: 0.615 }] },
  });
});
