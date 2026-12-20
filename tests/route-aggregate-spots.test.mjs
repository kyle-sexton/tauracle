import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createReadStream, existsSync } from 'node:fs';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { aggregateGuides, aggregateInputs } from '../tools/route-audit.mjs';
import { buildAggregate, readQuestData } from '../tools/route.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { skipIf } from './skip-if.mjs';

const STORE_NPC = join(repoRoot, 'data', 'forever', 'store', 'npc.jsonl');
const STORE_QUEST = join(repoRoot, 'data', 'forever', 'store', 'quest.jsonl');
const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua');
const missing = [
  aggregate('Horde'),
  aggregate('Alliance'),
  STORE_NPC,
  STORE_QUEST,
  join(repoRoot, 'data', 'quests', 'Horde'),
].filter((f) => !existsSync(f));
const skip = missing.length
  ? `missing ${missing.join(', ')} (node tools/route.mjs --aggregate)`
  : false;

async function storeSpawns(ids) {
  const wanted = new RegExp(`^\\{"id":(${ids.join('|')}),`);
  const out = new Map();
  for await (const line of createInterface({ input: createReadStream(STORE_NPC) })) {
    if (!wanted.test(line)) continue;
    const r = JSON.parse(line);
    out.set(
      r.id,
      (r.fields.spawns ?? []).map((s) => ({ uiMapId: s.uiMapId, x: s.x / 100, y: s.y / 100 })),
    );
  }
  return out;
}

async function storeQuest(id) {
  for await (const line of createInterface({ input: createReadStream(STORE_QUEST) }))
    if (line.startsWith(`{"id":${id},`)) return JSON.parse(line);
  return null;
}

let unweighed;
const allRoutable = () =>
  (unweighed ??= aggregateInputs('Alliance', { reputation: false }).then(
    (inputs) => buildAggregate(inputs).factions.Alliance,
  ));

const stepsOf = (guides, questId, kind) =>
  guides.flatMap((g) =>
    g.steps.filter((s) => s.elements.some((e) => e.questId === questId && e.kind === kind)),
  );
const gap = (p, points) =>
  Math.min(
    ...points.filter((q) => q.uiMapId === p.uiMapId).map((q) => Math.hypot(q.x - p.zx, q.y - p.zy)),
  );

test(
  "on real data, an aggregate item objective is placed where the item's winning source drops it, as the arrow aims",
  skipIf(skip),
  async () => {
    const spawns = await storeSpawns([9176, 6208]);
    const [gortesh] = stepsOf(await aggregateGuides('Alliance'), 3824, 'complete');
    assert.ok(
      gap(gortesh.point, spawns.get(9176)) <= 0.002,
      `Gor'tesh the Brute Lord's head drops from Gor'tesh (Wowhead's item page, the override): ${JSON.stringify(gortesh.point)}`,
    );
    const [guts] = stepsOf(await allRoutable(), 2928, 'complete');
    assert.ok(
      guts.point && gap(guts.point, spawns.get(6208)) <= 0.002,
      `Robo-mechanical Guts at a Caverndeep Invader spawn on the Eastern Kingdoms map: ${JSON.stringify(guts.point)}`,
    );
  },
);

test(
  'on real data, an aggregate giver who walks a path is placed on that path, where the arrow leads',
  skipIf(skip),
  async () => {
    const morin = readQuestData(join(repoRoot, 'data', 'quests'), 'Horde')
      .flatMap((m) => m.npcs)
      .find((n) => n.id === 2988);
    const path = morin.paths.flatMap((p) =>
      p.points.map(([x, y]) => ({ uiMapId: p.uiMapId, x, y })),
    );
    const turnins = stepsOf(await aggregateGuides('Horde'), 751, 'turnin');
    assert.ok(turnins.length > 0);
    for (const s of turnins)
      assert.ok(
        gap(s.point, path) <= 0.001,
        `The Ravaged Caravan turns in to Morin Cloudstalker on his walk: ${JSON.stringify(s.point)}`,
      );
  },
);

test(
  'on real data, an escort giver seen along its escort is offered where it stands in its quest zone',
  skipIf(skip),
  async () => {
    const spawns = (await storeSpawns([11218])).get(11218);
    const zone = (await storeQuest(5321)).fields.extra.zone.m;
    assert.ok(
      spawns.some((p) => p.uiMapId !== zone),
      'the store also lists Kerlonian Evershade along the escort, outside Darkshore',
    );
    const guides = await allRoutable();
    const accepts = stepsOf(guides, 5321, 'accept');
    assert.ok(accepts.length > 0);
    for (const s of accepts)
      assert.ok(
        gap(
          s.point,
          spawns.filter((p) => p.uiMapId === zone),
        ) <= 0.001,
        `The Sleeper Has Awakened is accepted from Kerlonian Evershade in Darkshore: ${JSON.stringify(s.point)}`,
      );
    assert.ok(
      guides
        .filter((g) =>
          g.steps.some((s) => s.elements.some((e) => e.questId === 5321 && e.kind === 'accept')),
        )
        .every((g) => g.uiMapId === zone),
    );
  },
);

test(
  'on real data, no aggregate step points at an unplaced instance spawn',
  skipIf(skip),
  async () => {
    for (const faction of ['Horde', 'Alliance']) {
      const off = (await aggregateGuides(faction)).flatMap((g) =>
        g.steps
          .filter((s) => s.point && (s.point.zx < 0 || s.point.zy < 0))
          .map((s) => `${g.name}:${s.text}`),
      );
      assert.deepEqual(off, [], faction);
    }
  },
);
