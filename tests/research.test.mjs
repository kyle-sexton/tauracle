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
  });
}
