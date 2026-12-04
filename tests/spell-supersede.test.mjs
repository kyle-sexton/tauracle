import { test } from 'node:test';
import assert from 'node:assert/strict';
import { supersedeRows } from '../tools/spell-supersede.mjs';
import { parseCsv } from '../tools/forever/lib/csv.mjs';

// Rows copied from wago.tools' DB2 exports for Forever build 1.60.1.71139 (SkillLineAbility, SpellEffect, SpellLevels,
// SpellName), cut to the columns the rule reads.
const table = (text) => parseCsv(text).rows.map((r) => r.values);
const real = {
  skillLineAbility: table(`ID,SkillLine,Spell,ClassMask
2326,56,528,16
2327,56,552,16
3267,237,475,128
6349,573,2893,1024
6350,573,3137,1024
6351,573,8946,1024
6352,573,2782,1024
6528,594,4987,2
6529,594,1152,2
8697,374,526,64
8698,374,2870,64
`),
  spellEffect: table(`ID,DifficultyID,EffectIndex,Effect,EffectTriggerSpell,EffectMiscValue_0,SpellID
1,0,0,6,10872,0,552
2,0,1,38,0,3,552
3,0,0,38,0,4,526
4,0,0,38,0,3,528
5,0,0,38,0,2,475
6,0,0,38,0,3,1152
7,0,1,38,0,4,1152
8,0,0,38,0,3,2870
9,0,0,38,0,2,2782
10,0,0,6,3137,0,2893
11,0,1,38,0,4,2893
12,0,0,38,0,4,3137
13,0,0,38,0,4,4987
14,0,1,38,0,3,4987
15,0,2,38,0,1,4987
16,0,0,38,0,4,8946
`),
  spellLevels: table(`DifficultyID,BaseLevel,SpellLevel,SpellID
0,32,32,552
0,14,14,528
0,8,8,1152
0,26,26,2893
0,0,26,3137
0,42,42,4987
0,14,14,8946
0,16,16,526
0,18,18,475
0,22,22,2870
0,24,24,2782
`),
  spellName: table(`ID,Name_lang
475,"Remove Lesser Curse"
526,"Cure Poison"
528,"Cure Disease"
552,"Abolish Disease"
1152,Purify
2782,"Remove Curse"
2893,"Abolish Poison"
4987,Cleanse
8946,"Cure Poison"
2870,"Cure Disease"
`),
};

test('a class dispel is superseded by a later spell of its class skill line that dispels every type it does', () => {
  const pairs = supersedeRows(real).map((r) => [r.spellId, r.supersededBy]);
  assert.deepEqual(pairs, [[528, 552], [1152, 4987], [8946, 2893]], 'Cure Disease -> Abolish Disease, Purify -> Cleanse, Cure Poison -> Abolish Poison');
});

test('each row names its spells and the db2 facts behind it', () => {
  const row = supersedeRows(real).find((r) => r.spellId === 8946);
  assert.equal(row.name, 'Cure Poison');
  assert.equal(row.byName, 'Abolish Poison');
  assert.equal(row.source, 'db2 SkillLineAbility skill line 573 class mask 1024; SpellEffect dispel types 4 within 4; SpellLevels 14 < 26');
});

test('another class, another skill line, an earlier level or a missing dispel type supersedes nothing', () => {
  const ids = new Set(supersedeRows(real).map((r) => r.spellId));
  for (const id of [475, 526, 2870, 2782, 552, 2893, 4987]) assert.ok(!ids.has(id), `${id} is superseded by nothing`);
});

test('a chain of three gives each spell every later one that covers it', () => {
  const chain = {
    skillLineAbility: table('ID,SkillLine,Spell,ClassMask\n1,9,101,4\n2,9,102,4\n3,9,103,4\n'),
    spellEffect: table('ID,DifficultyID,EffectIndex,Effect,EffectTriggerSpell,EffectMiscValue_0,SpellID\n1,0,0,38,0,4,101\n2,0,0,38,0,4,102\n3,0,1,38,0,3,102\n4,0,0,38,0,4,103\n5,0,1,38,0,3,103\n6,0,2,38,0,1,103\n'),
    spellLevels: table('DifficultyID,BaseLevel,SpellLevel,SpellID\n0,10,10,101\n0,20,20,102\n0,30,30,103\n'),
    spellName: table('ID,Name_lang\n101,A\n102,B\n103,C\n'),
  };
  assert.deepEqual(supersedeRows(chain).map((r) => [r.spellId, r.supersededBy]), [[101, 102], [101, 103], [102, 103]]);
});
