// data/research/bar-roles.json: the bar layout preview's roles (Features/BarLayout/Service.lua) are complete and cited.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const data = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'data', 'research', 'bar-roles.json'), 'utf8'));
const ROLES = ['attack', 'finisher', 'opener', 'area', 'control', 'situational', 'cooldown', 'buff', 'utility', 'travel',
  'profession', 'shared', 'skip'];
const ids = new Set(data.sources.map((s) => s.id));
// R marks a role placement (the behavior is cited by an S id beside it), so a basis cites at least one S id.
const refs = (basis) => basis.match(/\b(S\d+|R)\b/g) ?? [];
const cited = (basis) => refs(basis).some((id) => id !== 'R') && refs(basis).every((id) => ids.has(id));
const { classes: specClasses } = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'data', 'specs.json'), 'utf8'));
const tabsOf = Object.fromEntries(Object.values(specClasses).map((c) => [c.file, c.tabs]));
const nameOf = (e) => (typeof e === 'string' ? e : e.name);

test('every class names its pages, page 1 or a stance page each, with the forms that bring them', () => {
  for (const [cls, c] of Object.entries(data.classes)) {
    assert.ok(c.pages.length > 0, cls);
    for (const p of c.pages) {
      assert.ok(p.page === 1 || (p.page >= 7 && p.page <= 10), `${cls} ${p.key}`);
      if (p.page !== 1) assert.ok(p.spells?.length > 0, `${cls} ${p.key} names no form spell`);
    }
    for (const key of c.defaultPages) assert.ok(c.pages.some((p) => p.key === key), `${cls} default page ${key}`);
  }
});

test('every role group is a known role, cites its basis, and its spells name only the class\'s pages', () => {
  const groups = [['shared', data.shared], ...Object.entries(data.classes)];
  for (const [cls, c] of groups) {
    const pages = new Set([...(c.pages ?? []).map((p) => p.key), 'all']);
    for (const [role, g] of Object.entries(c.roles)) {
      assert.ok(ROLES.includes(role), `${cls} ${role}`);
      assert.ok(cited(g.basis), `${cls} ${role} basis "${g.basis}"`);
      for (const e of g.spells) {
        for (const p of (typeof e === 'string' ? [] : e.pages ?? [])) assert.ok(cls === 'shared' ? p === 'all' : pages.has(p), `${cls} ${nameOf(e)} page ${p}`);
        for (const r of Object.values(typeof e === 'string' ? {} : e.spec ?? {})) assert.ok(ROLES.includes(r), `${cls} ${nameOf(e)} spec role ${r}`);
        for (const [tab, list] of Object.entries(typeof e === 'string' ? {} : e.specPages ?? {})) {
          assert.ok(cls !== 'shared' && list.length > 0, `${cls} ${nameOf(e)} specPages ${tab}`);
          for (const p of list) assert.ok(pages.has(p) && p !== 'all', `${cls} ${nameOf(e)} specPages ${tab} page ${p}`);
        }
        for (const tab of Object.keys(typeof e === 'string' ? {} : { ...e.spec, ...e.specPages })) assert.ok(tabsOf[cls]?.includes(tab), `${cls} ${nameOf(e)} names talent tab ${tab}`);
      }
    }
  }
  for (const g of Object.values(data.items)) assert.ok(cited(g.basis));
});

test('no spell has two roles in one class, nor a class role and a shared one', () => {
  const shared = new Set(Object.values(data.shared.roles).flatMap((g) => g.spells.map(nameOf)));
  for (const [cls, c] of Object.entries(data.classes)) {
    const seen = new Set();
    for (const g of Object.values(c.roles)) {
      for (const name of g.spells.map(nameOf)) {
        assert.ok(!seen.has(name), `${cls} ${name} twice`);
        assert.ok(!shared.has(name), `${cls} ${name} also shared`);
        seen.add(name);
      }
    }
  }
});

test('the bar layout table spec reads every class file in data/research', () => {
  const dir = join(import.meta.dirname, '..', 'data', 'research');
  const spec = readFileSync(join(import.meta.dirname, 'lua', 'bar-layout.spec.lua'), 'utf8');
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.json'))) {
    const j = JSON.parse(readFileSync(join(dir, file), 'utf8'));
    if (j.class && j.spec) assert.match(spec, new RegExp(`^-- json: data/research/${file} __class_\\w+$`, 'm'), file);
  }
});

// Owner direction 2026-12-04 (decision D58): judgment from Classic is retired; every row cites a Forever source.
test('no basis rests on Classic judgment: the file has no J source and no basis names one', () => {
  assert.equal(ids.has('J'), false);
  const bases = [data.zones.basis, ...Object.values(data.items).map((g) => g.basis),
    ...[data.shared, ...Object.values(data.classes)].flatMap((c) => Object.values(c.roles).map((g) => g.basis))];
  for (const b of bases) assert.doesNotMatch(b, /\bJ\b/, b);
});
