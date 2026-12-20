import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { accountSaveFor, writeObserved } from '../tools/observed.mjs';

const wtfDir = join(import.meta.dirname, 'fixtures', 'observed');

const BRANNOC = {
  30: {
    questId: 30,
    objectives: [{ type: 'item', text: 'Pendant of the Sea Lion', numRequired: 1 }],
    poi: null,
    seenAt: 1764720200,
  },
  33: {
    questId: 33,
    objectives: [
      { type: 'item', text: 'Tough Wolf Meat', numRequired: 8 },
      { type: 'monster', text: 'Prowler slain', numRequired: 5 },
    ],
    poi: { uiMapId: 1429, x: 0.42, y: 0.66 },
    seenAt: 1764720100,
  },
  4641: { questId: 4641, objectives: [], poi: null, seenAt: 1764720300 },
};

function tempOut() {
  const dir = mkdtempSync(join(tmpdir(), 'p28a-observed-'));
  return { dir, file: join(dir, 'observed', 'quests.json') };
}

test('accountSaveFor finds the account-wide save of the account the character is on', () => {
  const cases = [
    { character: 'Brannoc', account: '77777#1' },
    { character: 'zulgha', account: '88888#1' },
  ];
  for (const { character, account } of cases) {
    assert.equal(
      accountSaveFor(wtfDir, character),
      join(wtfDir, 'Account', account, 'SavedVariables', 'Tauracle.lua'),
    );
  }
  assert.equal(accountSaveFor(wtfDir, 'Nobody'), null);
});

test('writeObserved writes each recorded quest keyed by quest id, in id order, with a null poi where the game gave none', async () => {
  const out = tempOut();
  try {
    const result = await writeObserved({ wtfDir, character: 'Brannoc', outFile: out.file });
    const text = readFileSync(out.file, 'utf8');
    assert.deepEqual(JSON.parse(text), BRANNOC);
    assert.deepEqual(Object.keys(JSON.parse(text)), ['30', '33', '4641']);
    assert.equal(text, `${JSON.stringify(BRANNOC, null, 2)}\n`);
    assert.deepEqual(result, { quests: 3, read: 3 });
  } finally {
    rmSync(out.dir, { recursive: true, force: true });
  }
});

test('writeObserved gives byte-identical output when run twice', async () => {
  const out = tempOut();
  try {
    await writeObserved({ wtfDir, character: 'Brannoc', outFile: out.file });
    const first = readFileSync(out.file, 'utf8');
    await writeObserved({ wtfDir, character: 'Brannoc', outFile: out.file });
    assert.equal(readFileSync(out.file, 'utf8'), first);
  } finally {
    rmSync(out.dir, { recursive: true, force: true });
  }
});

test('writeObserved keeps quests another account recorded, and the newer record of a quest both have', async () => {
  const out = tempOut();
  try {
    await writeObserved({ wtfDir, character: 'Zulgha', outFile: out.file });
    const older33 = {
      ...BRANNOC[33],
      objectives: [{ type: 'item', text: 'Tough Wolf Meat', numRequired: 10 }],
      seenAt: 1764000000,
    };
    const newer30 = {
      ...BRANNOC[30],
      objectives: [{ type: 'item', text: 'Half Pendant', numRequired: 2 }],
      seenAt: 1764999999,
    };
    const before = JSON.parse(readFileSync(out.file, 'utf8'));
    writeFileSync(
      out.file,
      `${JSON.stringify({ ...before, 30: newer30, 33: older33 }, null, 2)}\n`,
    );
    const result = await writeObserved({ wtfDir, character: 'Brannoc', outFile: out.file });
    const merged = JSON.parse(readFileSync(out.file, 'utf8'));
    assert.deepEqual(Object.keys(merged), ['30', '33', '818', '4641']);
    assert.deepEqual(merged[30], newer30);
    assert.deepEqual(merged[33], BRANNOC[33]);
    assert.deepEqual(merged[4641], BRANNOC[4641]);
    assert.deepEqual(merged[818], {
      questId: 818,
      objectives: [{ type: 'item', text: 'Intact Makrura Eye', numRequired: 4 }],
      poi: { uiMapId: 1411, x: 0.6, y: 0.5 },
      seenAt: 1764800000,
    });
    assert.deepEqual(result, { quests: 4, read: 3 });
  } finally {
    rmSync(out.dir, { recursive: true, force: true });
  }
});

test('writeObserved fails clearly for a character with no save file', async () => {
  const out = tempOut();
  try {
    await assert.rejects(
      writeObserved({ wtfDir, character: 'Nobody', outFile: out.file }),
      /no Tauracle save file for Nobody/,
    );
  } finally {
    rmSync(out.dir, { recursive: true, force: true });
  }
});
