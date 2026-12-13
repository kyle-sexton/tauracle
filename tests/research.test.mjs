import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { buildPlan, strayCommand } from '../tools/plan.mjs';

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
    for (const m of r.macros ?? []) checkMacro({ ...m, class: r.class }, ids);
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
const barRoles = read('data/research/bar-roles.json');
// A spell is named only by a {spellId} token (resolved to the client's own name in game), {a|b} for the first known;
// an item only by {item:a|b} (the first the bags hold) or a bar-roles.json items list by @key ({?item:@camp}, which tools/plan.mjs writes out), {food:a|b} / {drink:a|b} (the best the bags hold, the ids telling food from drink when the item does not) or {hpotion:a|b} / {mpotion:a|b} (the strongest healing or mana potion the bags hold); {?...} drops its line when nothing resolves; a form index only
// by {form:spellId}; {buff} is the next missing buff of the research buffs, "[@unit] Spell" (Features/CombatSetup/Service.lua Resolve). Lines that run code, step through a sequence or change settings stay out (research/macros.md).
const SPELL_COMMANDS = /^\/(cast|use|castrandom)\b/;
const TOKEN = /^(\{\??(item:|food:|drink:|hpotion:|mpotion:)?\d+(\|\d+)*\}|\{\??(item|food|drink|hpotion|mpotion):@\w+(\.\w+)?\}|\{buff\})$/;

const ITEM_NAME_ALLOWANCE = 24;
const SPELL_NAME_ALLOWANCE = 14;
function boundLength(body) {
  return body.replace(/\{\??form:([\d|]+)\}/g, (_, ids) => 'n/'.repeat(ids.split('|').length).slice(0, -1))
    .replace(/\{\??(item|food|drink|hpotion|mpotion):[^}]*\}/g, 'x'.repeat(ITEM_NAME_ALLOWANCE))
    .replace(/\{[^}]*\}/g, 'x'.repeat(SPELL_NAME_ALLOWANCE)).length;
}

function checkMacro(m, ids) {
  const what = `macro ${m.name}`;
  assert.match(m.name, /^TAUR_\w+$/, `${what} has a TAUR_ name`);
  assert.ok(m.name.length <= 16, `${what} name fits 16 characters`);
  assert.ok(ROLES.includes(m.role), `${what} role ${m.role}`);
  assert.ok(Number.isInteger(m.learnedAt) && m.learnedAt >= 1, `${what} learnedAt`);
  const refs = String(m.source ?? '').split(',').map((x) => x.trim()).filter(Boolean);
  assert.ok(refs.length > 0 && refs.every((id) => ids.has(id)), `${what} cites known sources`);
  assert.equal(typeof m.body, 'string');
  assert.ok(boundLength(m.body) <= 255, `${what} body fits 255 characters once its tokens resolve`);
  assert.equal(m.body, m.body.trim(), `${what} body has no leading or trailing blank`);
  assert.equal(strayCommand(m.body), undefined, `${what} uses only the commands of tools/plan.mjs`);
  for (const line of m.body.split('\n')) {
    const words = line.trim().match(/^(#showtooltip|\/\w+)\s*(.*)$/);
    assert.ok(words, `${what} line "${line}" is a command`);
    const [, command, rest] = words;
    if (command === '#showtooltip' || SPELL_COMMANDS.test(command)) {
      const args = rest.replace(/\[[^\]]*\]/g, ' ').split(/[;,]/).map((a) => a.trim().replace(/^!/, '')).filter(Boolean);
      for (const arg of args) assert.match(arg, TOKEN, `${what} names spell "${arg}" by a {spellId} or {item:id} token`);
    }
    for (const cond of rest.match(/\[[^\]]*\]/g) ?? []) {
      assert.ok(!/\{(?!\??form:\d+(\|\d+)*\})/.test(cond), `${what} conditional ${cond} uses only {form:spellId} tokens`);
    }
  }
  const classPages = new Set((barRoles.classes[m.class]?.pages ?? []).map((p) => p.key));
  for (const list of [m.pages, ...Object.values(m.modes ?? {}).map((o) => o?.pages)]) {
    for (const key of list ?? []) assert.ok(!m.class || classPages.has(key), `${what} page ${key} is a page of ${m.class}`);
  }
  const profiles = new Set(barRoles.modes.list.filter((x) => x.select === 'profile').map((x) => x.key));
  for (const [mode, over] of Object.entries(m.modes ?? {})) {
    assert.ok(profiles.has(mode), `${what} mode ${mode} is a profile of bar-roles.json modes`);
    if (over === 'skip') continue;
    assert.ok(Object.keys(over).every((k) => ['body', 'pages', 'bar', 'learnedAt'].includes(k)), `${what} mode ${mode} fields`);
    if (over.body !== undefined) checkMacro({ ...m, body: over.body, modes: undefined }, ids);
  }
  assert.ok(/\{\??(item:|food:|drink:|hpotion:|mpotion:)?\d+/.test(m.body) || /\{\??(item|hpotion|mpotion):@\w+/.test(m.body) || /^\/pet/m.test(m.body) || /\{buff\}/.test(m.body), `${what} names a spell or item by id or only commands the pet`);
}

test('the two played specs carry a cited macro set: a builder each, the Feral finisher and its combo points', () => {
  const feral = read('data/research/druid-feral.json');
  const hunter = read('data/research/hunter-beast-mastery.json');
  const sharedFile = read('data/research/shared-macros.json');
  const feralMacros = sharedFile.classes.DRUID.macros.filter((m) => m.specs?.includes(feral.spec));
  for (const [cls, macros] of [[feral.class, feralMacros], [hunter.class, hunter.macros]]) {
    assert.ok(macros.length > 0 && macros.length <= 18, `${cls} macro count`);
    assert.ok(macros.some((m) => m.role === 'builder'), `${cls} has a builder`);
    assert.equal(new Set(macros.map((m) => m.name)).size, macros.length, `${cls} macro names are unique`);
  }
  assert.ok(feralMacros.some((m) => m.role === 'finisher' && m.learnedAt <= 22), 'Feral has a finisher by level 22');
  assert.equal(feral.comboPoints.finisherAt, 5);
});

const shared = read('data/research/shared-macros.json');
const sharedIds = new Set(shared.sources.map((x) => x.id));
const sharedNames = new Set([...shared.macros, ...Object.values(shared.classes).flatMap((c) => c.macros ?? [])].map((m) => m.name));
const roles = read('data/research/bar-roles.json');
const plans = specs.map((s) => [s, buildPlan(s, read(s.research), shared, roles.items)]);

test('the shared macros are cited and checked like a class file\'s, and each class\'s buffs are its own buff spells', () => {
  for (const m of shared.macros) checkMacro(m, sharedIds);
  for (const [cls, c] of Object.entries(shared.classes)) {
    assert.ok(Object.values(classes).some((x) => x.file === cls), `${cls} is a class`);
    const classId = Object.keys(classes).find((id) => classes[id].file === cls);
    const scaleNames = new Set(specs.filter((s) => String(s.classId) === classId).map((s) => s.scaleName));
    for (const m of c.macros ?? []) {
      checkMacro({ ...m, class: cls }, sharedIds);
      for (const spec of m.specs ?? []) assert.ok(scaleNames.has(spec), `${cls} ${m.name} spec ${spec} is a ${cls} spec of specs.json`);
      if (m.specs) assert.ok(m.specs.length > 0, `${cls} ${m.name} names at least one spec`);
    }
    if ((c.macros ?? []).some((m) => m.body.includes('{buff}'))) assert.ok(c.buffs?.length > 0, `${cls} TAUR_Buff has buffs to cast`);
    const own = new Set((roles.classes[cls].roles.buff?.spells ?? []).map((x) => (typeof x === 'string' ? x : x.name)));
    for (const b of c.buffs ?? []) {
      assert.ok(b.spells.length > 0 && b.spells.every(Number.isInteger) && b.names.every(Number.isInteger), `${cls} buff ${b.name} spell ids`);
      assert.ok(own.has(b.name), `${cls} buff ${b.name} is one of the class's buff spells (bar-roles.json)`);
      const refs = String(b.source ?? '').split(',').map((x) => x.trim()).filter(Boolean);
      assert.ok(refs.length > 0 && refs.every((id) => sharedIds.has(id)), `${cls} buff ${b.name} cites known sources`);
    }
  }
});

// The potions QuestieDB's Forever item store names (X-Item-<id>-S), strongest first; each Forever copy beside the
// Classic potion of its name, ahead of it when a vendor sells the copy (X-Item-<id>-14: 223913, 223914 only); the
// Discolored potions by the top of what their Wowhead Forever tooltips restore (241650 3719, 247242 2125, 247241 1381,
// 247240 850, 247239 425, 4596 213), and Restored (a share of health or mana: 282011, 282013) last.
test('TAUR_Panic lists every Classic potion and its Forever copies by strength, a vendor-sold copy first', () => {
  const panic = shared.macros.find((m) => m.name === 'TAUR_Panic');
  assert.match(panic.body, /\{\?hpotion:@consumable\.healing\}/);
  assert.match(panic.body, /\{\?mpotion:@consumable\.mana\}/);
  assert.equal(roles.items.consumable.healing.join('|'), '241650|223913|13446|247242|247241|3928|288896|247240|223914|1710|287977|929|247239|858|287967|4596|118|287966|282011');
  assert.equal(roles.items.consumable.mana.join('|'), '13444|13443|288897|6149|3827|3385|287969|2455|287968|282013');
});

test('TAUR_Panic: a press a healthstone and the strongest healing potion, shift the strongest mana potion; no racial, no bandage, and its own nothing icon', () => {
  const panic = shared.macros.find((m) => m.name === 'TAUR_Panic');
  assert.deepEqual(panic.body.split('\n').map((l) => l.replace(/\{\?(\w+):.*$/, '$1')), ['/use [nomod:shift] item', '/use [mod:shift] mpotion', '/use [nomod:shift] hpotion']);
  assert.match(panic.body.split('\n')[0], /\{\?item:@healthstone\}$/);
  const potions = new Set(roles.items.consumable.potions);
  for (const id of [...roles.items.consumable.healing, ...roles.items.consumable.mana]) assert.ok(potions.has(id), `${id} is a potion of bar-roles.json`);
  assert.equal(panic.key, 'BUTTON5');
  const done = [...sharedNames].map((n) => [...shared.macros, ...Object.values(shared.classes).flatMap((c) => c.macros ?? [])].find((m) => m.name === n).doneIcon);
  assert.equal(done.filter((icon) => icon === panic.doneIcon).length, 1, 'its nothing icon is its own');
  assert.notEqual(panic.doneIcon, 'INV_Misc_QuestionMark');
});

test('no class file defines a shared macro again, nor buffs for a class whose buffs are shared', () => {
  for (const [s, file] of files) {
    const r = read(file);
    const mine = new Set([...shared.macros, ...(shared.classes[r.class]?.macros ?? [])].map((m) => m.name));
    for (const m of r.macros ?? []) assert.ok(!mine.has(m.name) && m.name !== 'TAUR_Target', `${file} defines ${m.name}, a shared macro`);
    if (shared.classes[classes[s.classId].file]?.buffs) assert.equal(r.buffs, undefined, `${file} buffs are shared`);
  }
});

test('every class and spec gets TAUR_EatDrink and TAUR_Panic, the same in every plan; TAUR_Heal and TAUR_Buff only where the class has them', () => {
  const pick = (plan, name) => (plan.macros ?? []).find((m) => m.name === name);
  const [, first] = plans[0];
  const eat = pick(first, 'TAUR_EatDrink');
  assert.equal(eat.icon, 'INV_Misc_Food_11');
  assert.equal(eat.doneIcon, 'Spell_Holy_Renew');
  const heals = new Set(), buffs = new Set();
  for (const [s, plan] of plans) {
    const what = `${classes[s.classId].file} ${s.scaleName}`;
    for (const name of ['TAUR_EatDrink', 'TAUR_Panic']) assert.deepEqual(pick(plan, name), pick(first, name), `${what} ${name}`);
    assert.equal(new Set(plan.macros.map((m) => m.name)).size, plan.macros.length, `${what} macro names are unique`);
    // Each macro's key setting has one default (Features/CombatSetup/Options.lua): its key in every plan.
    for (const m of plan.macros) {
      const elsewhere = plans.flatMap(([, p]) => p.macros).find((x) => x.name === m.name && x.key !== m.key);
      assert.equal(elsewhere, undefined, `${what} ${m.name} has one mouse button in every plan`);
    }
    const keys = plan.macros.filter((m) => m.key).map((m) => m.key);
    assert.equal(new Set(keys).size, keys.length, `${what} no two macros share a mouse button`);
    if (pick(plan, 'TAUR_Heal')) heals.add(classes[s.classId].file);
    const buff = pick(plan, 'TAUR_Buff');
    if (buff) {
      buffs.add(classes[s.classId].file);
      assert.ok(plan.buffs?.length > 0, `${what} TAUR_Buff has buffs`);
      assert.notEqual(buff.doneIcon, eat.doneIcon, `${what} TAUR_Buff's done icon differs from TAUR_EatDrink's beside it`);
    }
  }
  // A heal it can cast on a friend: not the hunter's Mend Pet nor the warlock's Health Funnel (pet only). A buff it keeps
  // up out of combat: not Battle Shout (no rage out of combat), a hunter's aspect (a choice, not a missing buff), nor
  // anything for a rogue.
  assert.deepEqual([...heals].sort(), ['DRUID', 'PALADIN', 'PRIEST', 'SHAMAN']);
  assert.deepEqual([...buffs].sort(), ['DRUID', 'MAGE', 'PALADIN', 'PRIEST', 'SHAMAN', 'WARLOCK']);
  const hunter = plans.find(([s]) => s.research.endsWith('hunter-beast-mastery.json'))[1];
  for (const m of read('data/research/hunter-beast-mastery.json').macros) assert.deepEqual(pick(hunter, m.name).body, m.body, `hunter ${m.name} kept`);
});

test('the macro check rejects /run, spell names in plain text and long names', () => {
  const ids = new Set(['S1']);
  const ok = { name: 'TAUR_Builder', role: 'builder', learnedAt: 1, source: 'S1', body: '#showtooltip\n/startattack\n/cast [stealth] {5221}; {1082}' };
  checkMacro(ok, ids);
  checkMacro({ ...ok, body: '/cast [noform:{form:768}] !{768}\n/cast [form:{form:768}] {1850}' }, ids);
  assert.throws(() => checkMacro({ ...ok, body: '/run print(1)' }, ids));
  for (const line of ['/dump SendChatMessage("hi","GUILD")', '/gquit', '/say hello', '/click Button', '/console x 1', '/RUN print(1)']) {
    assert.throws(() => checkMacro({ ...ok, body: `/cast {1082}\n${line}` }, ids), undefined, line);
    assert.throws(() => checkMacro({ ...ok, modes: { tank: { body: `/cast {1082}\n${line}` } } }, ids), undefined, `tank ${line}`);
  }
  assert.throws(() => checkMacro({ ...ok, body: '/cast Claw' }, ids));
  assert.throws(() => checkMacro({ ...ok, body: '/castsequence {1}, {2}' }, ids));
  checkMacro({ ...ok, body: '/use [combat] {?item:929|858}\n/cast {1328618|1079}' }, ids);
  assert.throws(() => checkMacro({ ...ok, body: '/use Healing Potion' }, ids));
  checkMacro({ ...ok, body: '/use [mod:shift] {?mpotion:3385|2455}\n/use [nomod:shift] {?hpotion:858|118}' }, ids);
  assert.throws(() => checkMacro({ ...ok, body: '/use [mod:shift] Minor Mana Potion' }, ids));
  assert.throws(() => checkMacro({ ...ok, name: 'Builder' }, ids));
  assert.throws(() => checkMacro({ ...ok, name: 'TAUR_ABCDEFGHIJKL' }, ids));
  assert.throws(() => checkMacro({ ...ok, source: 'S9' }, ids));
});
