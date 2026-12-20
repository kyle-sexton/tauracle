// Parsers of tools/forever/lib/wowhead.mjs over trimmed real Wowhead Forever pages (tests/fixtures/forever). Expected
// values are read off the fixture text by hand; loot chances are count / outof * 100 worked by hand from the rows'
// count and outof (4 decimals), spawn points are the g_mapperData coords as printed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  listRecord,
  looseJsonAt,
  parseEntityPage,
  parseListPage,
} from '../tools/forever/lib/wowhead.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'forever');
const fixture = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');

test('a capped JSON-keyed Listview gives its rows and the total its note states', () => {
  const page = parseListPage(fixture('wowhead-list/npcs.html'), 'npcs');
  assert.equal(page.page, 'npcs');
  assert.equal(page.total, 15601);
  assert.equal(page.truncated, true);
  assert.deepEqual(
    page.rows.map((r) => r.id),
    [227853, 266901, 4494],
  );
  assert.deepEqual(page.activeFilters, []);
});

test('a filtered slice under the cap has no note: its total is its row count, and its active filters are read', () => {
  const page = parseListPage(fixture('wowhead-list/npcs-filter-1-1000.html'), 'npcs');
  assert.equal(page.total, 2);
  assert.equal(page.truncated, false);
  assert.deepEqual(
    page.rows.map((r) => r.name),
    ["Bhag'thera", 'Swamp Jaguar'],
  );
  assert.deepEqual(page.activeFilters, [
    { id: 37, select: 2, value: 1 },
    { id: 37, select: 5, value: 1000 },
  ]);
});

test('item rows held in `var listviewitems` with unquoted keys are read as data', () => {
  const page = parseListPage(fixture('wowhead-list/items.html'), 'items');
  assert.equal(page.total, 23854);
  assert.deepEqual(
    page.rows.map((r) => [r.id, r.name, r.popularity]),
    [
      [647, 'Destiny', 4968],
      [730, 'Murloc Eye', 3049],
      [769, 'Chunk of Boar Meat', 1778],
    ],
  );
});

test('the application/json listviews script gives rows and its totalCount', () => {
  const page = parseListPage(fixture('wowhead-list/objects.html'), 'objects');
  assert.equal(page.total, 5310);
  assert.deepEqual(
    page.rows.map((r) => r.id),
    [613713, 176582],
  );
});

test('an uncapped literal Listview totals its rows', () => {
  const page = parseListPage(fixture('wowhead-list/factions.html'), 'factions');
  assert.deepEqual([page.total, page.truncated], [2, false]);
  assert.deepEqual(
    page.rows.map((r) => r.name),
    ['The Watchers', 'Timbermaw Hold'],
  );
});

test('a page without the list (a challenge page) is a parse error, not an empty list', () => {
  assert.throws(() => parseListPage('<title>Just a moment...</title>', 'npcs'), /no npcs listview/);
});

test('looseJsonAt reads single-quoted strings and unquoted keys without evaluating', () => {
  assert.deepEqual(looseJsonAt("x = [{a: 'it\\'s', \"b\": [1, 'x:y'], c_2:true}]", 4), [
    { a: "it's", b: [1, 'x:y'], c_2: true },
  ]);
});

test('a list row becomes a contract record: mapped fields, envChange status, the rest under extra', () => {
  const [npc] = parseListPage(fixture('wowhead-list/npcs.html'), 'npcs').rows;
  const r = listRecord('npc', npc);
  assert.equal(r.id, 227853);
  assert.equal(r.source, 'wowhead-list');
  assert.deepEqual(
    [r.fields.name, r.fields.level, r.fields.minLevel, r.fields.zoneIds, r.fields.envChange],
    ['Pix Xizzix', 60, 60, [33], 'updated'],
  );
  assert.deepEqual(r.fields.extra.envChangeLabels, ['vendor_changed']);
  assert.equal(r.fields.extra.tag, 'Undermine Trader');
  assert.equal(r.fields.extra.popularity, undefined);
  assert.match(r.hash, /^[0-9a-f]{64}$/);

  const [item] = parseListPage(fixture('wowhead-list/items.html'), 'items').rows;
  const i = listRecord('item', item).fields;
  assert.deepEqual(
    [i.name, i.itemLevel, i.minLevel, i.quality, i.slot, i.class, i.subclass],
    ['Destiny', 57, 52, 4, 17, 2, 8],
  );
  assert.equal(i.faction, undefined, 'no side on the row: no faction');
});

test('popularity alone does not change a record hash; a data change does', () => {
  const [npc] = parseListPage(fixture('wowhead-list/npcs.html'), 'npcs').rows;
  assert.equal(listRecord('npc', { ...npc, popularity: 1 }).hash, listRecord('npc', npc).hash);
  assert.notEqual(listRecord('npc', { ...npc, maxlevel: 61 }).hash, listRecord('npc', npc).hash);
});

test('an NPC page gives loot with chances, other loot under extra, and spawns in percent', () => {
  const f = parseEntityPage('npc', fixture('wowhead-page/npc-157.html'));
  assert.deepEqual(f.loot, [
    { itemId: 723, chance: 32.3907 },
    { itemId: 731, chance: 37.4253 },
  ]);
  assert.deepEqual(f.extra.skinning, [
    { itemId: 783, chance: 5.348 },
    { itemId: 2318, chance: 59.5094 },
  ]);
  assert.deepEqual(f.spawns, [
    { uiMapId: 1436, x: 34.9, y: 57.8 },
    { uiMapId: 1436, x: 39.1, y: 40.8 },
  ]);
  assert.equal(f.sells, undefined, 'no sells listview: no sells field');
});

test('a vendor page gives the item ids it sells, with stock (-1 unlimited) and cost under extra', () => {
  const f = parseEntityPage('npc', fixture('wowhead-page/npc-66.html'));
  assert.deepEqual(f.sells, [2320, 2324]);
  assert.deepEqual(f.extra.stock, [
    { itemId: 2320, stock: -1, cost: [[10, [], []]] },
    { itemId: 2324, stock: -1, cost: [[25, [], []]] },
  ]);
  assert.deepEqual(f.spawns, [{ uiMapId: 1429, x: 41.8, y: 67 }]);
  assert.equal(f.loot, undefined, 'no drops listview: no loot field');
});

test('a trainer page gives the spells it teaches with their training cost, and a recipe its skill level', () => {
  assert.deepEqual(parseEntityPage('npc', fixture('wowhead-page/npc-4218.html')).teaches, [
    { spellId: 99, cost: 300 },
    { spellId: 339, cost: 200 },
  ]);
  assert.deepEqual(parseEntityPage('npc', fixture('wowhead-page/npc-1103.html')).teaches, [
    { spellId: 2385, cost: 50, skillAt: 10 },
    { spellId: 2386, cost: 200, skillAt: 40 },
  ]);
  assert.equal(
    parseEntityPage('npc', fixture('wowhead-page/npc-66.html')).teaches,
    undefined,
    'no teaches listview: no teaches field',
  );
});

test('an object page gives contains, its outof read from the row modes when the row lacks one', () => {
  const f = parseEntityPage('object', fixture('wowhead-page/object-119.html'));
  assert.deepEqual(f.contains, [{ itemId: 1349, chance: 100 }]);
  assert.deepEqual(f.spawns, [
    { uiMapId: 1431, x: 33.3, y: 76.5 },
    { uiMapId: 1431, x: 33.4, y: 76.3 },
  ]);
});

test('item pages give drop, object and vendor sources; a capped sold-by list is flagged', () => {
  assert.deepEqual(parseEntityPage('item', fixture('wowhead-page/item-1006.html')).sources, [
    { kind: 'drop', id: 330, chance: 90.0477 },
    { kind: 'drop', id: 525, chance: 0.0041 },
  ]);
  assert.deepEqual(parseEntityPage('item', fixture('wowhead-page/item-1309.html')).sources, [
    { kind: 'object', id: 32, chance: 100 },
  ]);
  const f = parseEntityPage('item', fixture('wowhead-page/item-159.html'));
  assert.deepEqual(f.sources, [
    { kind: 'vendor', id: 151 },
    { kind: 'vendor', id: 152 },
  ]);
  assert.deepEqual(f.extra.otherSources, [
    { view: 'contained-in-item', id: 6307, chance: 0.0835 },
    { view: 'contained-in-item', id: 6353, chance: 0.1541 },
    { view: 'pick-pocketed-from', id: 2025, chance: 3.4483 },
    { view: 'pick-pocketed-from', id: 2029, chance: 3.0303 },
  ]);
  assert.deepEqual(f.extra.cappedViews, ['sold-by']);
});
