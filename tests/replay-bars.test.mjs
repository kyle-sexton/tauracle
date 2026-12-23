import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { loadConfig, repoRoot } from '../tools/config.mjs';
import { savePath } from '../tools/journal.mjs';
import { formatReplay, readCharacter, replayBars } from '../tools/replay-bars.mjs';
import { skipIf } from './skip-if.mjs';

const CHARACTER = 'Turok';

test('a journal with no trainer visit takes the level the leveling tracker saved, so a noticed spell gets the rank of that level', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-replay-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const folder = join(dir, 'WTF', 'Account', '1', 'Realm', 'Testchar-Realm');
  mkdirSync(join(folder, 'SavedVariables'), { recursive: true });
  writeFileSync(join(folder, 'macros-cache.txt'), '');
  writeFileSync(
    join(folder, 'SavedVariables', 'Tauracle.lua'),
    `TauracleCharacter = { leveling = { snap = { level = 5 } }, barLayout = { seen = { Wrath = 5176 }, noticed = "Moonfire" } }
TauracleJournal = { entries = {
  { kind = "bars", data = { slots = "1=spell:Wrath:5176" } },
  { kind = "bar-layout-preview", data = { slots = "1=spell:Wrath:5176", spec = "Balance (0 points)" } },
  { kind = "macro-branch", data = { stances = "" } },
} }`,
  );
  const list = join(dir, 'forever', 'out', 'wowhead-list');
  mkdirSync(list, { recursive: true });
  writeFileSync(
    join(list, 'spell.jsonl'),
    [
      [5176, 'Wrath', 1],
      [8921, 'Moonfire', 4],
      [8924, 'Moonfire', 10],
    ]
      .map(([id, name, level]) => JSON.stringify({ id, fields: { name, level, classMask: 1024 } }))
      .join('\n'),
  );
  const real = await readCharacter('Testchar', {
    config: { wowRoot: dir },
    foreverDir: join(dir, 'forever'),
  });
  assert.equal(real.level, 5);
  assert.deepEqual(real.book, [
    { name: 'Wrath', id: 5176 },
    { name: 'Moonfire', id: 8921 },
  ]);
});

const inputs = [];

function missing() {
  let config;
  try {
    config = loadConfig();
  } catch (e) {
    return e.message;
  }
  const save = savePath(join(config.wowRoot, 'WTF'), CHARACTER);
  if (!save) return `no Tauracle save for ${CHARACTER}`;
  const spells = join(repoRoot, 'data', 'forever', 'out', 'wowhead-list', 'spell.jsonl');
  if (!existsSync(spells)) return 'no data/forever spell list (node tools/forever.mjs --daily)';
  inputs.push(save, join(config.wowRoot, 'WTF'), spells);
  return false;
}

let skip = missing();
let character;
if (!skip) {
  try {
    character = await readCharacter(CHARACTER);
  } catch (e) {
    if (!/journal lacks/.test(e.message)) throw e;
    skip = e.message;
  }
}

test(`bar replay: ${CHARACTER}'s real bars and macros`, skipIf(skip), async (t) => {
  t.diagnostic(`real data: ${inputs.join(', ')}`);
  const out = await replayBars(character);
  t.diagnostic(formatReplay(CHARACTER, out));
  const bear = out.pages.find((p) => p.key === 'bear');

  await t.test('Bear Form key 1 casts Maul and key 2 Demoralizing Roar', () => {
    assert.ok(bear, `no Bear Form page laid out: ${JSON.stringify(out.pages.map((p) => p.key))}`);
    assert.deepEqual(
      bear.keys.slice(0, 2).map((k) => k.casts),
      ['Maul', 'Demoralizing Roar'],
    );
  });

  await t.test('no new spell lands on keys 1 to 5 of a page, which hold their role only', () => {
    const added = out.changes
      .filter((c) => /=empty>spell:/.test(c))
      .map((c) => Number(c.split('=')[0]));
    assert.deepEqual(
      added.filter((slot) =>
        out.pages.some((p) => slot > (p.page - 1) * 12 && slot <= (p.page - 1) * 12 + 5),
      ),
      [],
    );
  });

  await t.test('no TAUR macro drops its Bear Form branch', () => {
    assert.deepEqual(
      Object.entries(out.dropped).filter(([, ids]) => ids.length > 0),
      [],
    );
  });

  await t.test('the mode line reads Mode: Solo out of a group', () => {
    assert.equal(out.mode, 'Mode: Solo');
  });

  await t.test('the preview and its offer write nothing to the bars', () => {
    assert.equal(out.writes.bars, 0);
  });
});
