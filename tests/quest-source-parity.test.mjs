/**
 * A rewrite pin: the Tauracle_Data QuestSource against the QuestieDB one it replaced, on the owner's installed QuestieDB
 * and compiled zone table (tools/data/quests-parity.mjs). Skipped on a machine without the install or without
 * addon/Tauracle_Data/Zones.lua (node tools/data.mjs). It proves sameness with QuestieDB, not correctness.
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, loadConfig } from '../tools/config.mjs';
import { questParity } from '../tools/data/quests-parity.mjs';
import { skipIf } from './skip-if.mjs';
import { tempDir } from './temp-dir.mjs';

function installedQuestieDB() {
  try {
    const dir = join(loadConfig().wowRoot, 'Interface', 'AddOns');
    return existsSync(join(dir, 'QuestieDB')) ? dir : null;
  } catch {
    return null;
  }
}

const addonsDir = installedQuestieDB();
const zones = join(addonRoot, 'Tauracle_Data', 'Zones.lua');
const skip = !addonsDir
  ? 'no installed QuestieDB (tauracle.config.json wowRoot)'
  : !existsSync(zones)
    ? 'no addon/Tauracle_Data/Zones.lua'
    : false;

for (const faction of ['Horde', 'Alliance']) {
  test(
    `every method answers as QuestieDB did for a sample of ${faction} quests and the NPCs and items they name`,
    skipIf(skip, 300_000),
    async () => {
      const { compared, differences, maps } = await questParity({
        addonsDir,
        faction,
        every: 7,
        zones,
      });
      assert.ok(compared > 5000, `compared ${compared}`);
      assert.deepEqual(differences.slice(0, 10), []);
      for (const [uiMapId, { a, b }] of Object.entries(maps))
        assert.equal(b, a, `quests on map ${uiMapId}`);
    },
  );
}

test('a QuestieDB that does not load leaves no temporary folder behind', async (t) => {
  const root = tempDir(t, 'parity-load-');
  const temp = join(root, 'temp');
  mkdirSync(temp);
  writeFileSync(join(root, 'Zones.lua'), '');
  const before = { ...process.env };
  t.after(() => Object.assign(process.env, { TMPDIR: '', TEMP: '', ...before }));
  Object.assign(process.env, { TMPDIR: temp, TEMP: temp });
  await assert.rejects(
    questParity({ addonsDir: join(root, 'AddOns'), zones: join(root, 'Zones.lua') }),
    { code: 'ENOENT' },
  );
  assert.deepEqual(readdirSync(temp), []);
});
