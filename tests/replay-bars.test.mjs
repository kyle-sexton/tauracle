import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { loadConfig, repoRoot } from '../tools/config.mjs';
import { savePath } from '../tools/journal.mjs';
import { formatReplay, readCharacter, replayBars } from '../tools/replay-bars.mjs';

const CHARACTER = 'Turok';

function missing() {
  let config;
  try {
    config = loadConfig();
  } catch (e) {
    return e.message;
  }
  if (!savePath(join(config.wowRoot, 'WTF'), CHARACTER)) return `no Tauracle save for ${CHARACTER}`;
  if (!existsSync(join(repoRoot, 'data', 'forever', 'out', 'wowhead-list', 'spell.jsonl'))) return 'no data/forever spell list (node tools/forever.mjs --daily)';
  return false;
}

const skip = missing();

test(`bar replay: ${CHARACTER}'s real bars and macros`, { skip }, async (t) => {
  const out = await replayBars(await readCharacter(CHARACTER));
  t.diagnostic(formatReplay(CHARACTER, out));
  const bear = out.pages.find((p) => p.key === 'bear');

  await t.test('Bear Form key 1 casts Maul and key 2 Demoralizing Roar, and no Bear Form key is empty', () => {
    assert.ok(bear, `no Bear Form page laid out: ${JSON.stringify(out.pages.map((p) => p.key))}`);
    assert.deepEqual(bear.keys.slice(0, 2).map((k) => k.casts), ['Maul', 'Demoralizing Roar']);
    assert.deepEqual(bear.keys.filter((k) => !k.action).map((k) => k.key), []);
  });

  await t.test('no TAUR macro drops its Bear Form branch', () => {
    assert.deepEqual(Object.entries(out.dropped).filter(([, ids]) => ids.length > 0), []);
  });

  await t.test('the mode line reads Mode: Solo out of a group', () => {
    assert.equal(out.mode, 'Mode: Solo');
  });

  await t.test('the preview and its offer write nothing to the bars', () => {
    assert.equal(out.writes.bars, 0);
  });
});
