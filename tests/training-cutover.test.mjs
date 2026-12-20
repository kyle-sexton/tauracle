import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { loadConfig, repoRoot } from '../tools/config.mjs';
import { buildData } from '../tools/data.mjs';
import { extractAll } from '../tools/forever/extract.mjs';
import { readWhatsTraining } from '../tools/vendor.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const storeDir = join(repoRoot, 'data', 'forever', 'store');
const CLASSES = {
  WARRIOR: [1, 2],
  PALADIN: [1, 2],
  HUNTER: [3, 2],
  ROGUE: [1, 2],
  PRIEST: [1, 5],
  SHAMAN: [11, 2],
  MAGE: [1, 5],
  WARLOCK: [1, 5],
  DRUID: [4, 6],
};
const LEVELS = [10, 20, 40, 60];

let addonsDir;
function missing() {
  for (const f of ['spell.jsonl', 'npc.jsonl'])
    if (!existsSync(join(storeDir, f)))
      return `no ${f} in data/forever/store (node tools/forever.mjs --daily)`;
  try {
    addonsDir = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  } catch (e) {
    return e.message;
  }
  if (!existsSync(join(addonsDir, 'WhatsTraining', 'Classes', 'Camelot')))
    return 'WhatsTraining is not installed';
  return false;
}

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

async function both(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-training-cutover-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  await extractAll({ addonsDir, out, sources: ['whatstraining'], log: () => {} });
  const { domains } = await buildData({
    storeDir,
    outRoot: out,
    extractRoot: out,
    patrols: new Map(),
  });
  const { byClass, data } = await readWhatsTraining(
    addonsDir,
    join(repoRoot, 'data', 'spell-supersede.json'),
  );
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Zones.lua', 'Training.lua'])
    await lua.doString(readFileSync(join(out, 'Tauracle_Data', f), 'utf8'));
  await lua.doString('__addon_ns = {}');
  for (const f of [
    'addon/Tauracle/Core/Boot.lua',
    'addon/Tauracle/Core/ClientApi/Base.lua',
    'addon/Tauracle/Core/ClientApi/Frames.lua',
    'addon/Tauracle/Sources/TauracleData/Adapter.lua',
    'addon/Tauracle/Sources/TauracleData/Trainer.lua',
    'tests/lua/support/WhatsTrainingSource.lua',
  ]) {
    lua.global.set('__src', readFileSync(join(repoRoot, f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  await lua.doString(
    `__addon_ns.TrainerSpells = ${toLua(byClass)}\n__addon_ns.TrainerData = ${toLua(data)}`,
  );
  const ask = async (adapter, call) => {
    await lua.doString(
      `__answer = __addon_ns.SourceAdapters.${adapter}.provides.TrainerSource:${call}`,
    );
    return globalAsJson(lua, '__answer');
  };
  return { ask, report: domains.training };
}

const byId = (list) => new Map((list ?? []).map((s) => [s.spellId, s]));
const sorted = (list) => [...(list ?? [])].sort((a, b) => a - b);

test(
  "the Tauracle_Data TrainerSource gives WhatsTraining's answers but for the disagreements it reports, on the real store",
  skipIf(missing()),
  async (t) => {
    const { ask, report } = await both(t);
    const kinds = new Map();
    for (const d of report.disagreements) kinds.set(`${d.class}:${d.spellId}:${d.kind}`, d);
    const reported = (token, id, ...names) => names.some((k) => kinds.has(`${token}:${id}:${k}`));
    t.diagnostic(
      `training rows=${report.rows} bytes=${report.bytes} disagreements=${report.disagreements.length}`,
    );
    const unexplained = [];
    for (const [token, races] of Object.entries(CLASSES)) {
      for (const [faction, race] of [
        ['Alliance', races[0]],
        ['Horde', races[1]],
      ]) {
        for (const level of LEVELS) {
          const call = `SpellsFor("${token}", "${faction}", ${level}, ${race})`;
          const now = byId(await ask('TauracleDataTrainer', call));
          const was = byId(await ask('WhatsTraining', call));
          for (const id of new Set([...now.keys(), ...was.keys()])) {
            const a = now.get(id),
              b = was.get(id);
            if (!a || !b) {
              if (!reported(token, id, 'store-only', 'side', 'level'))
                unexplained.push(`${call} ${id} only ${a ? 'now' : 'before'}`);
              continue;
            }
            if (a.level !== b.level && !reported(token, id, 'level'))
              unexplained.push(`${call} ${id} level ${a.level} was ${b.level}`);
            if (a.cost !== b.cost && !reported(token, id, 'cost'))
              unexplained.push(`${call} ${id} cost ${a.cost} was ${b.cost}`);
            if (
              JSON.stringify(sorted(a.requiredIds)) !== JSON.stringify(sorted(b.requiredIds)) ||
              a.requiredTalentId !== b.requiredTalentId
            ) {
              if (reported(token, id, 'first-rank')) continue;
              unexplained.push(
                `${call} ${id} requires ${a.requiredIds}/${a.requiredTalentId} was ${b.requiredIds}/${b.requiredTalentId}`,
              );
            }
          }
        }
        assert.deepEqual(
          await ask('TauracleDataTrainer', `TrainerFactions("${token}", "${faction}")`),
          await ask('WhatsTraining', `TrainerFactions("${token}", "${faction}")`),
          `${token} ${faction} reputations`,
        );
        const quests = async (adapter) =>
          (
            await ask(adapter, `QuestSpells("${token}", ${races[faction === 'Alliance' ? 0 : 1]})`)
          ).sort((x, y) => x.spellId - y.spellId);
        assert.deepEqual(
          await quests('TauracleDataTrainer'),
          await quests('WhatsTraining'),
          `${token} quest spells`,
        );
      }
      const first = (group) => kinds.get(`${token}:${group[1]}:first-rank`)?.store ?? group[0];
      assert.deepEqual(
        await ask('TauracleDataTrainer', `RankGroups("${token}")`),
        (await ask('WhatsTraining', `RankGroups("${token}")`)).map((group) => [
          first(group),
          ...group.slice(1),
        ]),
        `${token} rank groups`,
      );
    }
    assert.deepEqual(unexplained, [], 'every spell list difference is a reported disagreement');

    const pets = await ask('TauracleDataTrainer', 'PetAbilities("HUNTER")');
    for (const id of Object.keys(await ask('WhatsTraining', 'PetAbilities("HUNTER")')))
      assert.equal(pets[id], true, `pet ability ${id} kept`);
    const tome = (list) => list.sort((x, y) => x.itemId - y.itemId);
    assert.deepEqual(
      tome(await ask('TauracleDataTrainer', 'Tomes("WARLOCK")')),
      tome(await ask('WhatsTraining', 'Tomes("WARLOCK")')),
    );

    const rankCost = new Set(
      report.disagreements.filter((d) => d.kind === 'rank-cost').map((d) => d.spellId),
    );
    const ranks = await ask('TauracleDataTrainer', 'RankUps()');
    for (const [line, list] of Object.entries(await ask('WhatsTraining', 'RankUps()'))) {
      const now = ranks[line].map((r) => ({
        ...r,
        cost: rankCost.has(r.spell) ? 'reported' : r.cost,
      }));
      const was = list.map((r) => ({ ...r, cost: rankCost.has(r.spell) ? 'reported' : r.cost }));
      assert.deepEqual(now, was, `profession ${line} ranks`);
    }

    const moved = new Set(
      report.disagreements
        .filter((d) => d.kind === 'weapon-master')
        .map((d) => `${d.spellId}:${d.npc}`),
    );
    for (const [token] of Object.entries(CLASSES)) {
      for (const faction of ['Alliance', 'Horde']) {
        const shape = (list) =>
          list
            .sort((x, y) => x.spellId - y.spellId)
            .map((w) => ({
              ...w,
              masters: w.masters.map((m) =>
                moved.has(`${w.spellId}:${m.npc}`)
                  ? m.npc
                  : { npc: m.npc, uiMapId: m.uiMapId, x: m.x, y: m.y },
              ),
            }));
        const now = shape(
          await ask('TauracleDataTrainer', `WeaponSkills("${token}", "${faction}")`),
        );
        const was = shape(await ask('WhatsTraining', `WeaponSkills("${token}", "${faction}")`));
        assert.deepEqual(now, was, `${token} ${faction} weapon skills`);
      }
    }
  },
);
