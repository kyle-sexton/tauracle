// Wowhead Forever tooltip JSON (nether.wowhead.com/forever/tooltip/<type>/<id>) -> contract records, one parser per
// type. Expected values are read by hand off the committed fixtures (tests/fixtures/forever/wowhead-tooltip/).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ParseError } from '../tools/consensus.mjs';
import {
  PARSERS,
  TYPES,
  parseTooltipJson,
  toRecord,
  tooltipUrl,
} from '../tools/forever/lib/tooltip.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'forever', 'wowhead-tooltip');
const body = (name) => readFileSync(join(dir, `${name}.txt`), 'utf8').replace(/^--[^\n]*\n/, '');
/** Area id -> uiMapId as QuestieDB's areaIdToUiMapId.lua lists them (Durotar, Silverpine Forest, Molten Core). */
const AREAS = new Map([
  [14, 1411],
  [130, 1421],
  [2717, 232],
]);
const parse = (type, name, areas = AREAS) => parseTooltipJson(type, body(name), { areas });

test('one parser per tooltip type and the nether url for each', () => {
  assert.deepEqual([...TYPES].sort(), ['item', 'npc', 'object', 'quest', 'spell', 'zone']);
  assert.deepEqual(Object.keys(PARSERS).sort(), [...TYPES].sort());
  assert.equal(tooltipUrl('npc', 3100), 'https://nether.wowhead.com/forever/tooltip/npc/3100');
});

test('a weapon: quality, item level, required level, slot, class:subclass, stat lines, damage and sell price', () => {
  const f = parse('item', 'item-19019');
  assert.equal(f.name, 'Thunderfury, Blessed Blade of the Windseeker');
  assert.equal(f.quality, 5);
  assert.equal(f.itemLevel, 80);
  assert.equal(f.minLevel, 60);
  assert.equal(f.slot, 'One-Hand');
  assert.equal(f.class, 2);
  assert.equal(f.subclass, 7);
  assert.deepEqual(f.stats, {
    Agility: 5,
    Stamina: 8,
    'Fire Resistance': 8,
    'Nature Resistance': 9,
  });
  assert.deepEqual(f.extra.damage, { min: 44, max: 115 });
  assert.equal(f.extra.speed, 1.9);
  assert.equal(f.extra.dps, 41.84);
  assert.equal(f.extra.durability, 125);
  assert.equal(f.extra.bind, 'Binds when picked up');
  assert.equal(f.extra.unique, true);
  assert.equal(f.extra.sellPrice, 255355, '25g 53s 55c, as the &xml feed sellprice states');
  assert.deepEqual(f.extra.spells, [21992]);
  assert.match(f.extra.effects[0], /^Chance on hit: Blasts your enemy with lightning/);
});

test('armor counts as a stat; an equip rating stays under its Wowhead rating id', () => {
  const f = parse('item', 'item-2580');
  assert.equal(f.quality, 2);
  assert.equal(f.itemLevel, 12);
  assert.equal(f.minLevel, 7);
  assert.equal(f.slot, 'Back');
  assert.deepEqual(f.stats, { Armor: 11 });
  assert.deepEqual(f.extra.ratings, { 41: 1 });
  assert.equal(f.extra.bind, 'Binds when equipped');
  assert.equal(f.extra.sellPrice, 67);
  assert.equal(f.class, undefined, 'the tooltip names no class:subclass for this cape');
});

test('a bag has slots and no stats; a random-enchantment item says so', () => {
  const bag = parse('item', 'item-4240');
  assert.equal(bag.extra.bagSlots, 8);
  assert.equal(bag.stats, undefined);
  assert.equal(bag.slot, undefined);
  assert.equal(bag.extra.sellPrice, 300);
  const neck = parse('item', 'item-12040');
  assert.equal(neck.slot, 'Neck');
  assert.equal(neck.class, 4);
  assert.equal(neck.subclass, -3);
  assert.equal(neck.extra.randomEnchantment, true);
  assert.equal(neck.extra.sellPrice, 4164);
});

test("an NPC: level range, type and rank, zone, and every coordinate as a spawn on the zone's uiMap", () => {
  const f = parse('npc', 'npc-3100');
  assert.equal(f.name, 'Elder Mottled Boar');
  assert.equal(f.minLevel, 8);
  assert.equal(f.level, 9);
  assert.equal(f.extra.creatureType, 'Beast');
  assert.equal(f.extra.rank, 'Normal');
  assert.deepEqual(f.zoneIds, [14]);
  assert.equal(f.spawns.length, 85);
  assert.deepEqual(f.spawns[0], { uiMapId: 1411, x: 35.5, y: 56.2 });
  assert.deepEqual(f.spawns.at(-1), { uiMapId: 1411, x: 58.8, y: 27.5 });
  assert.equal(f.extra.coords, undefined, 'mapped coordinates are spawns, not kept twice');
});

test('a trainer keeps its title; a single level is the level alone', () => {
  const f = parse('npc', 'npc-3156');
  assert.equal(f.extra.title, 'Warlock Trainer');
  assert.equal(f.level, 9);
  assert.equal(f.minLevel, undefined);
  assert.deepEqual(f.spawns, [{ uiMapId: 1411, x: 40.6, y: 68.4 }]);
});

test('a boss with unknown level and no coordinates has a zone and no spawns', () => {
  const f = parse('npc', 'npc-11502');
  assert.equal(f.level, undefined);
  assert.equal(f.extra.rank, 'Boss');
  assert.equal(f.extra.creatureType, 'Elemental');
  assert.deepEqual(f.zoneIds, [2717]);
  assert.equal(f.spawns, undefined);
});

test('coordinates on a zone with no known uiMap stay under extra.coords and make no spawns', () => {
  const f = parse('npc', 'npc-3156', new Map());
  assert.equal(f.spawns, undefined);
  assert.deepEqual(f.extra.coords, { zone: 14, points: [[40.6, 68.4]] });
});

test('an object: its lines and spawns', () => {
  const f = parse('object', 'object-177844');
  assert.equal(f.name, 'Strange Lockbox');
  assert.deepEqual(f.extra.lines, ['Container']);
  assert.deepEqual(f.zoneIds, [130]);
  assert.deepEqual(f.spawns, [
    { uiMapId: 1421, x: 29.6, y: 29.4 },
    { uiMapId: 1421, x: 29.6, y: 29.5 },
  ]);
});

test('a quest: its objective text and each requirement with its count', () => {
  assert.deepEqual(parse('quest', 'quest-33'), {
    name: 'Wolves Across the Border',
    objectives: [
      {
        kind: 'text',
        text: 'Bring 8 pieces of Tough Wolf Meat to Eagan Peltskinner outside Northshire Abbey.',
      },
      { kind: 'requirement', text: 'Tough Wolf Meat', count: 8 },
    ],
  });
  assert.deepEqual(parse('quest', 'quest-5').objectives, [
    { kind: 'text', text: 'Speak with Chef Grual.' },
  ]);
});

test('a spell: required level, tooltip lines and description', () => {
  const f = parse('spell', 'spell-133');
  assert.equal(f.name, 'Fireball');
  assert.equal(f.minLevel, 1);
  assert.deepEqual(f.extra.lines, [
    'Fireball',
    'Level 60',
    '30 Mana',
    '35 yd range',
    '1.5 sec cast',
    'Requires Mage',
    'Requires level 1',
  ]);
  assert.equal(
    f.extra.description,
    'Hurls a fiery ball that causes 15 to 23 Fire damage and an additional 2 Fire damage over 4 sec.',
  );
});

test('a zone: level range, territory and faction', () => {
  const f = parse('zone', 'zone-14');
  assert.equal(f.name, 'Durotar');
  assert.equal(f.minLevel, 1);
  assert.equal(f.level, 10);
  assert.equal(f.faction, 'H');
  assert.equal(f.extra.territory, 'Horde');
  assert.equal(f.extra.zoneType, 'Zone');
});

test('the not-found body and non-JSON are parse errors', () => {
  assert.throws(() => parseTooltipJson('npc', body('npc-1'), { areas: AREAS }), ParseError);
  assert.throws(() => parseTooltipJson('npc', '<html>', { areas: AREAS }), ParseError);
});

test('a record carries id, type, source, fields and the raw body hash', () => {
  const r = toRecord('zone', 14, body('zone-14'), 'abc', { areas: AREAS });
  assert.deepEqual(Object.keys(r), ['id', 'type', 'source', 'fields', 'hash']);
  assert.equal(r.id, 14);
  assert.equal(r.type, 'zone');
  assert.equal(r.source, 'wowhead-tooltip');
  assert.equal(r.hash, 'abc');
  assert.equal(r.fields.name, 'Durotar');
});
