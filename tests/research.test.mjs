import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { basename, join } from 'node:path';

const root = join(import.meta.dirname, '..');
const { classes, specs } = JSON.parse(readFileSync(join(root, 'data', 'specs.json'), 'utf8'));
const read = (path) => JSON.parse(readFileSync(join(root, path), 'utf8'));

test('specs.json lists every Pawn Forever class and spec once (28 over 9 classes)', () => {
  assert.equal(Object.keys(classes).length, 9);
  assert.equal(specs.length, 28);
  assert.equal(new Set(specs.map((s) => `${s.classId}:${s.specId}`)).size, 28);
  for (const s of specs) assert.ok(classes[s.classId], `class ${s.classId} has a classes entry`);
});

test('each class has exactly one leveling spec, and each talent tab exactly one primary spec', () => {
  for (const [classId, c] of Object.entries(classes)) {
    const mine = specs.filter((s) => String(s.classId) === classId);
    assert.equal(mine.filter((s) => s.leveling === true).length, 1, `${c.file} leveling spec`);
    for (let tab = 1; tab <= c.tabs.length; tab += 1) {
      assert.equal(mine.filter((s) => s.tab === tab && s.primaryForTab === true).length, 1, `${c.file} tab ${tab} primary`);
    }
    for (const s of mine) assert.ok(s.tab >= 1 && s.tab <= c.tabs.length, `${s.scaleName} tab in range`);
  }
});

// The refresh job's live overlay (data/live/research/, git-ignored) must meet the same bar as the tracked files.
const live = (s) => join('data', 'live', 'research', basename(s.research));
const files = [...specs.map((s) => [s, s.research]), ...specs.filter((s) => existsSync(join(root, live(s)))).map((s) => [s, live(s)])];

for (const [s, file] of files) {
  test(`research for ${classes[s.classId]?.file} ${s.scaleName} (${file}) is complete and cited`, () => {
    assert.ok(existsSync(join(root, file)), `${file} exists`);
    const r = read(file);
    const c = classes[s.classId];
    assert.match(r.asOf, /^\d{4}-\d{2}-\d{2}$/);
    assert.equal(r.class, c.file);
    assert.equal(r.spec, s.scaleName);
    const ids = new Set(r.sources.map((x) => x.id));
    assert.ok(r.sources.filter((x) => x.forever === true && /^https:\/\//.test(x.url)).length >= 2, 'two or more Forever sources with URLs');
    const cited = (list, what) => {
      for (const item of list) {
        const refs = String(item.source ?? '').split(',').map((x) => x.trim()).filter(Boolean);
        assert.ok(refs.length > 0 && refs.every((id) => ids.has(id)), `${what} ${JSON.stringify(item).slice(0, 80)} cites known sources`);
      }
    };
    assert.ok(r.talents.length > 0, 'has a talent order');
    cited(r.talents, 'talent');
    cited(r.statPriority, 'stat');
    cited(r.weapons, 'weapon');
    for (const t of r.talents) {
      assert.ok(c.tabs.includes(t.tree), `talent tree ${t.tree} is one of ${c.tabs.join(', ')}`);
      assert.ok(Number.isInteger(t.level) && Number.isInteger(t.rank) && t.rank >= 1, `talent ${t.talent} level and rank`);
    }
    assert.ok(Array.isArray(r.armor) && r.armor.length > 0, 'armor types');
    for (const m of r.macros ?? []) checkMacro(m, ids);
    if (r.macros?.some((m) => m.body.includes('{buff}'))) assert.ok(r.buffs?.length > 0, 'a {buff} macro has buffs to cast');
    for (const b of r.buffs ?? []) {
      assert.ok(b.spells.length > 0 && b.spells.every(Number.isInteger) && b.names.every(Number.isInteger), `buff ${b.name} spell ids`);
    }
    cited(r.buffs ?? [], 'buff');
    if (r.comboPoints !== undefined) {
      assert.ok(Number.isInteger(r.comboPoints.finisherAt) && r.comboPoints.finisherAt >= 1 && r.comboPoints.finisherAt <= 5, 'finisherAt 1..5');
      cited([r.comboPoints], 'comboPoints');
    }
  });
}

const ROLES = ['builder', 'finisher', 'opener', 'utility'];
// A spell is named only by a {spellId} token (resolved to the client's own name in game), {a|b} for the first known;
// an item only by {item:a|b} (the first the bags hold) or {food:a|b} / {drink:a|b} (the best the bags hold, the ids telling food from drink when the item does not); {?...} drops its line when nothing resolves; a form index only
// by {form:spellId}; {buff} is the next missing buff of the research buffs, "[@unit] Spell" (Features/CombatSetup/Service.lua Resolve). Lines that run code, step through a sequence or change settings stay out (research/macros.md).
const SPELL_COMMANDS = /^\/(cast|use|castrandom)\b/;
const BANNED = /^\/(run|script|console|castsequence|click)\b/i;
const TOKEN = /^(\{\??(item:|food:|drink:)?\d+(\|\d+)*\}|\{buff\})$/;

function checkMacro(m, ids) {
  const what = `macro ${m.name}`;
  assert.match(m.name, /^TAUR_\w+$/, `${what} has a TAUR_ name`);
  assert.ok(m.name.length <= 16, `${what} name fits 16 characters`);
  assert.ok(ROLES.includes(m.role), `${what} role ${m.role}`);
  assert.ok(Number.isInteger(m.learnedAt) && m.learnedAt >= 1, `${what} learnedAt`);
  const refs = String(m.source ?? '').split(',').map((x) => x.trim()).filter(Boolean);
  assert.ok(refs.length > 0 && refs.every((id) => ids.has(id)), `${what} cites known sources`);
  assert.equal(typeof m.body, 'string');
  assert.ok(m.body.length <= 255, `${what} body fits 255 characters`);
  assert.equal(m.body, m.body.trim(), `${what} body has no leading or trailing blank`);
  for (const line of m.body.split('\n')) {
    assert.ok(!BANNED.test(line.trim()), `${what} line "${line}" is not allowed`);
    const words = line.trim().match(/^(#showtooltip|\/\w+)\s*(.*)$/);
    assert.ok(words, `${what} line "${line}" is a command`);
    const [, command, rest] = words;
    if (command === '#showtooltip' || SPELL_COMMANDS.test(command)) {
      const args = rest.replace(/\[[^\]]*\]/g, ' ').split(/[;,]/).map((a) => a.trim().replace(/^!/, '')).filter(Boolean);
      for (const arg of args) assert.match(arg, TOKEN, `${what} names spell "${arg}" by a {spellId} or {item:id} token`);
    }
    for (const cond of rest.match(/\[[^\]]*\]/g) ?? []) {
      assert.ok(!/\{(?!form:\d+\})/.test(cond), `${what} conditional ${cond} uses only {form:spellId} tokens`);
    }
  }
  assert.ok(/\{\??(item:|food:|drink:)?\d+/.test(m.body) || /^\/pet/m.test(m.body) || /\{buff\}/.test(m.body), `${what} names a spell or item by id or only commands the pet`);
}

test('the two played specs carry a cited macro set: a builder each, the Feral finisher and its combo points', () => {
  const feral = read('data/research/druid-feral.json');
  const hunter = read('data/research/hunter-beast-mastery.json');
  for (const r of [feral, hunter]) {
    assert.ok(r.macros.length > 0 && r.macros.length <= 18, `${r.class} macro count`);
    assert.ok(r.macros.some((m) => m.role === 'builder'), `${r.class} has a builder`);
    assert.equal(new Set(r.macros.map((m) => m.name)).size, r.macros.length, `${r.class} macro names are unique`);
  }
  assert.ok(feral.macros.some((m) => m.role === 'finisher' && m.learnedAt <= 22), 'Feral has a finisher by level 22');
  assert.equal(feral.comboPoints.finisherAt, 5);
});

test('TAUR_EatDrink is one macro for every class: the same body, bread icon and done icon wherever a research file has it', () => {
  const eat = read('data/research/druid-feral.json').macros.find((m) => m.name === 'TAUR_EatDrink');
  const buff = read('data/research/druid-feral.json').macros.find((m) => m.name === 'TAUR_Buff');
  assert.equal(eat.icon, 'INV_Misc_Food_11');
  assert.equal(eat.doneIcon, 'Spell_Holy_Renew');
  assert.notEqual(eat.doneIcon, buff.doneIcon, 'its done icon differs from TAUR_Buff\'s beside it');
  for (const [, file] of files) {
    const m = (read(file).macros ?? []).find((x) => x.name === 'TAUR_EatDrink');
    if (m) assert.deepEqual([m.body, m.icon, m.doneIcon], [eat.body, eat.icon, eat.doneIcon], `${file} TAUR_EatDrink`);
  }
});

test('the macro check rejects /run, spell names in plain text and long names', () => {
  const ids = new Set(['S1']);
  const ok = { name: 'TAUR_Builder', role: 'builder', learnedAt: 1, source: 'S1', body: '#showtooltip\n/startattack\n/cast [stealth] {5221}; {1082}' };
  checkMacro(ok, ids);
  checkMacro({ ...ok, body: '/cast [noform:{form:768}] !{768}\n/cast [form:{form:768}] {1850}' }, ids);
  assert.throws(() => checkMacro({ ...ok, body: '/run print(1)' }, ids));
  assert.throws(() => checkMacro({ ...ok, body: '/cast Claw' }, ids));
  assert.throws(() => checkMacro({ ...ok, body: '/castsequence {1}, {2}' }, ids));
  checkMacro({ ...ok, body: '/use [combat] {?item:929|858}\n/cast {1328618|1079}' }, ids);
  assert.throws(() => checkMacro({ ...ok, body: '/use Healing Potion' }, ids));
  assert.throws(() => checkMacro({ ...ok, name: 'Builder' }, ids));
  assert.throws(() => checkMacro({ ...ok, name: 'TAUR_ABCDEFGHIJKL' }, ids));
  assert.throws(() => checkMacro({ ...ok, source: 'S9' }, ids));
});
