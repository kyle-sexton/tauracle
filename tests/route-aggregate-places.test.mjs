import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { clientMaps, MISSING_MAPS } from './client-maps.mjs';
import { aggregateGuides } from '../tools/route-audit.mjs';
import { aggregateInputs, buildAggregate, readArrowQuestData } from '../tools/route.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { readJsonl } from '../tools/forever/lib/jsonl.mjs';
import { globalAsJson } from '../tools/lua.mjs';
import { loadAdapter, run, stubEngine } from '../tools/questie.mjs';
import { skipIf } from './skip-if.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const DATA = join(addonRoot, 'Tauracle_Data');
const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua');
const noAggregate =
  ['Horde', 'Alliance'].every((f) => existsSync(aggregate(f))) &&
  existsSync(join(STORE, 'npc.jsonl'))
    ? false
    : 'missing Aggregate.lua or the store';
const noData =
  existsSync(join(DATA, 'Quests.lua')) && existsSync(join(STORE, 'npc.jsonl'))
    ? false
    : 'missing Tauracle_Data/Quests.lua or the store';

const COARSE_THREAD = 2320;
const TAZANS_SATCHEL = 7209;

async function storeNpcs(keep) {
  const out = [];
  for await (const r of readJsonl(join(STORE, 'npc.jsonl'))) if (keep(r)) out.push(r);
  return out;
}
const sellers = (itemId) =>
  storeNpcs(
    (r) =>
      (r.fields?.sells ?? []).includes(itemId) ||
      (r.fields?.extra?.sells ?? []).some((s) => s.itemId === itemId),
  );
const droppers = (itemId) =>
  storeNpcs((r) => (r.fields?.loot ?? []).some((s) => s.itemId === itemId));
const spawnNear = (npcs, p, within = 0.006) =>
  npcs.some((n) =>
    (n.fields.spawns ?? []).some(
      (s) => s.uiMapId === p.uiMapId && Math.hypot(s.x / 100 - p.x, s.y / 100 - p.y) <= within,
    ),
  );

const completes = (guides, questId) =>
  guides.flatMap((g) =>
    g.steps.filter((s) => s.elements[0].kind === 'complete' && s.elements[0].questId === questId),
  );
const pointOf = (s) => ({ uiMapId: s.point.uiMapId, x: s.point.zx, y: s.point.zy });

for (const faction of ['Horde', 'Alliance']) {
  test(
    `on real data, every unguarded ${faction} aggregate step has a place to walk to`,
    skipIf(noAggregate),
    async () => {
      const guides = await aggregateGuides(faction);
      const solo = (s) => !(s.guards ?? []).some((x) => x.kind === 'group');
      const blind = guides.flatMap((g) =>
        g.steps
          .filter((s) => solo(s) && !s.point)
          .map((s) => `${g.name}: ${s.elements[0].kind} ${s.elements[0].questId} ${s.text}`),
      );
      assert.deepEqual(
        blind,
        [],
        "a step with no place is only a group quest's, inside its instance",
      );
    },
  );
}

test(
  'on real data, an aggregate item a vendor sells is bought where a seller the store witnessed stands',
  skipIf(noAggregate),
  async () => {
    const [step] = completes(await aggregateGuides('Horde'), 375).filter(
      (s) => s.text === 'Buy Coarse Thread',
    );
    assert.ok(step?.point, 'The Chill of Death (375) has a step that buys its Coarse Thread');
    assert.ok(
      spawnNear(await sellers(COARSE_THREAD), pointOf(step)),
      `${JSON.stringify(step.point)} is where an NPC whose store stock lists Coarse Thread stands`,
    );
  },
);

test(
  "on real data, an aggregate item held in a container is collected where the container's dropper stands",
  skipIf(noAggregate),
  async () => {
    const [step] = completes(await aggregateGuides('Horde'), 1858);
    assert.equal(step?.text, "Collect Tazan's Logbook");
    assert.ok(
      spawnNear(await droppers(TAZANS_SATCHEL), pointOf(step)),
      `${JSON.stringify(step.point)} is where an NPC whose store loot lists Tazan's Satchel stands`,
    );
  },
);

test(
  'on real data, a quest whose objective is only inside a dungeon is on the aggregate route only behind the group guard',
  skipIf(noAggregate),
  async () => {
    for (const faction of ['Horde', 'Alliance']) {
      const steps = (await aggregateGuides(faction)).flatMap((g) =>
        g.steps.filter((s) => s.elements[0].questId === 6921),
      );
      assert.ok(
        faction !== 'Horde' || steps.length > 0,
        'Horde: Amongst the Ruins (6921) is routed for a group',
      );
      assert.ok(
        steps.every((s) => (s.guards ?? []).some((x) => x.kind === 'group')),
        `${faction}: Amongst the Ruins (6921), its Fathom Stone in Blackfathom Deeps (store zone 719, Dungeon)`,
      );
    }
  },
);

test(
  "on real data, no step shows a developers' mark (The Turncoat 92643, Destruction in Deadmines 92753)",
  skipIf(noAggregate),
  async () => {
    for (const faction of ['Horde', 'Alliance']) {
      const texts = (await aggregateGuides(faction)).flatMap((g) =>
        g.steps.map((s) => s.text ?? ''),
      );
      assert.deepEqual(
        texts.filter((t) => /\bDNT\b|kill credit/i.test(t)),
        [],
        faction,
      );
    }
  },
);

test(
  'on real data, a dungeon quest whose quest-data target is another creature than the one it asks for is a group quest that never points at the wrong creature',
  skipIf(noAggregate || MISSING_MAPS[0] || false),
  async () => {
    const steps = (await aggregateGuides('Horde')).flatMap((g) =>
      g.steps.filter((s) => s.elements[0].questId === 96986),
    );
    assert.ok(steps.length > 0, 'Horde: The Grave Knight (96986) is routed for a group');
    assert.ok(steps.every((s) => (s.guards ?? []).some((x) => x.kind === 'group')));
    const kills = steps.filter((s) => s.elements[0].kind === 'complete');
    assert.ok(
      kills.every((s) => !/Modera/.test(s.text ?? '')),
      'Image of Archmage Modera is not its target',
    );
    const { maps } = clientMaps();
    const world = ({ uiMapId, zx, zy }) => {
      const [w, h, left, top] = maps[uiMapId];
      return [left - zx * w, top - zy * h];
    };
    const dalaran = world({ uiMapId: 1416, zx: 0.16, zy: 0.69 });
    assert.deepEqual(
      kills
        .filter((s) => s.point && Math.hypot(...world(s.point).map((v, i) => v - dalaran[i])) > 100)
        .map((s) => s.point),
      [],
      'a place it has is the City of Dalaran, not where Image of Archmage Modera stands',
    );
  },
);

const ASK = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local function objective(questId, itemId)
  for _, o in ipairs(s:Quest(questId).objectives) do if o.id == itemId then return o end end
end
local thread, logbook = objective(375, ${COARSE_THREAD}), objective(1858, 7295)
__out = { thread = { points = thread.points, npcs = thread.npcs, mobs = thread.mobs }, logbook = { npcs = logbook.npcs, points = logbook.points } }
`;

async function askData(faction) {
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, {
      dataAddon: DATA,
      plan: join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua'),
    });
    await run(lua, join(DATA, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(
      lua,
      join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'),
      'Tauracle/Sources/TauracleData/Quests.lua',
      '"Tauracle"',
      '__tauracle',
    );
    await lua.doString(ASK);
    return await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
}

test(
  "on real data, the quest port places a sold item at the player's own faction's sellers and a contained item at its container's dropper",
  skipIf(noData),
  async () => {
    const thread = await sellers(COARSE_THREAD);
    const side = (letter) => thread.filter((n) => n.fields?.extra?.friendlyTo === letter);
    for (const faction of ['Horde', 'Alliance']) {
      const out = await askData(faction);
      assert.ok(out.thread.points?.length > 0, `${faction}: Coarse Thread has a place`);
      assert.deepEqual(out.thread.npcs ?? [], [], `${faction}: a vendor is no mob to kill`);
      assert.equal(out.thread.mobs, undefined);
      assert.ok(
        out.thread.points.some((p) => spawnNear(thread, p)),
        `${faction}: the places are where Coarse Thread sellers stand`,
      );
      const other = side(faction === 'Horde' ? 'A' : 'H');
      assert.ok(other.length > 0, 'the store knows sellers of the other faction');
      assert.ok(
        !out.thread.points.some(
          (p) =>
            spawnNear(other, p, 0.0001) &&
            !spawnNear(side(faction === 'Horde' ? 'H' : 'A'), p, 0.0001),
        ),
        `${faction}: no point is only another faction's seller`,
      );
      const tazan = await droppers(TAZANS_SATCHEL);
      assert.ok(
        out.logbook.npcs.some((id) => tazan.some((n) => n.id === id)),
        `${faction}: Tazan's Logbook comes from a dropper of Tazan's Satchel`,
      );
    }
  },
);

const storeRows = {};
async function storeSpawns(type, ids) {
  if (!storeRows[type]) {
    storeRows[type] = new Map();
    for await (const r of readJsonl(join(STORE, `${type}.jsonl`)))
      storeRows[type].set(r.id, {
        id: r.id,
        fields: { spawns: r.fields?.spawns, extra: { vendors: r.fields?.extra?.vendors } },
      });
  }
  return ids.map((id) => storeRows[type].get(id)).filter(Boolean);
}
const itemVendors = async (itemId) =>
  (await storeSpawns('item', [itemId]))[0]?.fields?.extra?.vendors ?? [];
const stepOf = (guides, questId, text) =>
  completes(guides, questId).find((s) => s.text.startsWith(text));

const PORT_POINTS = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
__out = {}
for i, o in ipairs(s:Quest(__quest).objectives) do __out[i] = o.points end
`;

async function portPoints(faction, questId) {
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, {
      dataAddon: DATA,
      plan: join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua'),
    });
    await run(lua, join(DATA, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(
      lua,
      join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'),
      'Tauracle/Sources/TauracleData/Quests.lua',
      '"Tauracle"',
      '__tauracle',
    );
    await lua.doString(`__quest = ${questId}`);
    await lua.doString(PORT_POINTS);
    return Object.values(await globalAsJson(lua, '__out')).map((points) =>
      Object.values(points ?? {}),
    );
  } finally {
    lua.global.close();
  }
}

const LOST_ONES_QUEST = 93429;
const LOST_ONE_HUNTER_KILLS = [759, 760, 761, 762, 763, 1106];

for (const faction of ['Horde', 'Alliance']) {
  test(
    `on real data, the ${faction} aggregate kill step stands on a spawn the game's quest port gives it, where the store places the kill`,
    skipIf(noAggregate || noData),
    async () => {
      const step = stepOf(
        await aggregateGuides(faction),
        LOST_ONES_QUEST,
        'Slay 10 Lost Ones in the Fallow Sanctuary.',
      );
      assert.ok(step?.point, `${LOST_ONES_QUEST} has its Lost One Hunter kill step`);
      const [points] = await portPoints(faction, LOST_ONES_QUEST);
      assert.ok(
        points.some(
          (p) =>
            p.uiMapId === step.point.uiMapId &&
            Math.hypot(p.x - step.point.zx, p.y - step.point.zy) < 0.0005,
        ),
        `${JSON.stringify(step.point)} is one of the port's ${points.length} spawns`,
      );
      assert.ok(
        spawnNear(await storeSpawns('npc', LOST_ONE_HUNTER_KILLS), pointOf(step)),
        `${JSON.stringify(step.point)} is a store spawn of ${LOST_ONE_HUNTER_KILLS.join(', ')}`,
      );
    },
  );
}

test(
  'on real data, an aggregate item held in an object or sold by a vendor the store places stays on the route, placed there',
  skipIf(noAggregate),
  async () => {
    const cases = [
      ['Horde', 8309, "Collect Hive'Regal Rubbing", 'object', [180453]],
      ['Alliance', 8309, "Collect Hive'Regal Rubbing", 'object', [180453]],
      ['Alliance', 95988, 'Buy Fresh Chum', 'npc', await itemVendors(271657)],
      ['Alliance', 95988, 'Buy Expired Poison', 'npc', await itemVendors(271654)],
      ['Alliance', 95988, 'Buy Goblin Degreaser', 'npc', await itemVendors(271653)],
      ['Horde', 97186, 'Buy Enriched Manna Biscuit', 'npc', await itemVendors(13724)],
      ['Horde', 7625, 'Buy Xorothian Stardust', 'npc', await itemVendors(18687)],
      ['Horde', 375, 'Buy Coarse Thread', 'npc', await itemVendors(2320)],
      ['Alliance', 288, 'Buy Flagon of Dwarven Honeymead', 'npc', await itemVendors(2594)],
    ];
    const guides = {
      Horde: await aggregateGuides('Horde'),
      Alliance: await aggregateGuides('Alliance'),
    };
    for (const [faction, questId, text, type, ids] of cases) {
      const step = stepOf(guides[faction], questId, text);
      assert.ok(step?.point, `${faction} ${questId} has "${text}"`);
      assert.ok(
        ids.length && spawnNear(await storeSpawns(type, ids), pointOf(step)),
        `${faction} ${questId} "${text}" at ${JSON.stringify(step.point)}, where the store places ${type} ${ids.join(', ')}`,
      );
    }
  },
);

test(
  'on real data, the Horde aggregate leaves out Coolant Heads Prevail (713) and Gyro... What? (714): Frost Oil is placed only on Cenarion Hold Infantry, friendly to both factions',
  skipIf(noAggregate),
  async () => {
    const guides = await aggregateGuides('Horde');
    const named = (q) =>
      guides.flatMap((g) =>
        g.steps
          .filter((s) => s.elements.some((e) => e.questId === q))
          .map((s) => `${g.name} ${s.text}`),
      );
    assert.deepEqual(
      [...named(713), ...named(714)],
      [],
      'a quest whose item no player can loot has no step; 714 waits on 713',
    );
    assert.ok(named(7625).length > 0, 'the Horde aggregate names other vendor-item quests (7625)');
  },
);

test(
  "on real data, a quest whose aggregated objective list no source places keeps QuestieDB's placed targets on the aggregate route before the worth rule weighs it",
  skipIf(noAggregate),
  async () => {
    const guides = buildAggregate(await aggregateInputs()).factions;
    const cases = [
      ['Horde', 96018, "Use Shen'dralar Pylon", 'object', [577959, 577960]],
      ['Alliance', 96018, "Use Shen'dralar Pylon", 'object', [577959, 577960]],
      ['Alliance', 98386, 'Use Tarantula Egg', 'object', [673101]],
      ['Horde', 97292, "Use Othmar's Head", 'object', [460007]],
    ];
    for (const [faction, questId, text, type, ids] of cases) {
      const steps = completes(guides[faction], questId).filter((s) => s.text.startsWith(text));
      assert.ok(steps.length, `${faction} ${questId} has "${text}"`);
      for (const step of steps)
        assert.ok(
          spawnNear(await storeSpawns(type, ids), pointOf(step)),
          `${faction} ${questId} "${text}" at ${JSON.stringify(step.point)}, where the store places ${type} ${ids.join(', ')}`,
        );
    }
    for (const questId of [1435, 95006, 96786, 95125]) {
      const steps = completes(guides.Horde, questId);
      assert.ok(
        steps.length && steps.every((s) => s.point),
        `Horde ${questId} is on the route with a place for every objective`,
      );
    }
  },
);

const OTHER_SIDE_CAPITALS = { Horde: [1453, 1455, 1457], Alliance: [1454, 1456, 1458] };
const CALL_OF_FIRE = 1525;
const LOCH_MODAN = 1432;

test(
  "on real data, no aggregate step of a quest only its own faction's races take points into the other faction's capitals or starting zones, and Call of Fire (1525) collects Fire Tar outside Loch Modan",
  skipIf(noAggregate),
  async () => {
    const leveling = JSON.parse(
      readFileSync(join(repoRoot, 'data', 'research', 'leveling-zones.json'), 'utf8'),
    );
    const guides = {
      Horde: await aggregateGuides('Horde'),
      Alliance: await aggregateGuides('Alliance'),
    };
    const mapOf = new Map([...guides.Horde, ...guides.Alliance].map((g) => [g.zone, g.uiMapId]));
    const early = (faction) =>
      new Set(leveling.factions[faction].filter((b) => b.from === 1).flatMap((b) => b.zones));
    const races = new Map();
    for (const faction of ['Horde', 'Alliance'])
      for (const row of await readArrowQuestData(DATA, faction))
        for (const q of row.quests ?? []) races.set(q.id, q.races);
    const SIDE = { Horde: 2 + 16 + 32 + 128 + 2 ** 33, Alliance: 1 + 4 + 8 + 64 + 2 ** 32 };
    const ownOnly = (mask, faction) =>
      typeof mask === 'number' &&
      mask > 0 &&
      (BigInt(mask) & BigInt(SIDE[faction === 'Horde' ? 'Alliance' : 'Horde'])) === 0n;
    for (const [faction, other] of [
      ['Horde', 'Alliance'],
      ['Alliance', 'Horde'],
    ]) {
      const theirs = new Set(
        [...early(other)]
          .filter((z) => !early(faction).has(z))
          .map((z) => mapOf.get(z))
          .filter(Boolean)
          .concat(OTHER_SIDE_CAPITALS[faction]),
      );
      const solo = (s) => !(s.guards ?? []).some((x) => x.kind === 'group');
      const wrong = guides[faction].flatMap((g) =>
        g.steps
          .filter(
            (s) =>
              solo(s) &&
              s.point &&
              theirs.has(s.point.uiMapId) &&
              ownOnly(races.get(s.elements[0].questId), faction),
          )
          .map(
            (s) =>
              `${s.elements[0].questId} ${s.elements[0].kind} at ${g.name} -> ${s.point.uiMapId}`,
          ),
      );
      assert.deepEqual(wrong, [], `${faction}: ${wrong.length} steps`);
      if (faction === 'Horde') {
        const fireTar = guides.Horde.flatMap((g) => g.steps).filter(
          (s) => s.elements[0].questId === CALL_OF_FIRE && s.elements[0].kind === 'complete',
        );
        assert.ok(
          fireTar.length && fireTar.every((s) => s.point.uiMapId !== LOCH_MODAN),
          'Call of Fire (1525) collects its Fire Tar outside Loch Modan',
        );
      }
    }
  },
);

test(
  "on real data, each faction's Body and Heart sends its druid to the Lunaclaw Spirit on his own side of Kalimdor",
  skipIf(noAggregate),
  async () => {
    const zones = async (faction, questId) => [
      ...new Set(completes(await aggregateGuides(faction), questId).map((s) => s.point.uiMapId)),
    ];
    assert.deepEqual(
      await zones('Alliance', 6001),
      [1439],
      "the Night Elf's Body and Heart (6001): Darkshore, where QuestieDB loaded for the Alliance places the spirit (data/quests/Alliance)",
    );
    assert.deepEqual(
      await zones('Horde', 6002),
      [1413],
      "the Tauren's Body and Heart (6002): The Barrens, where QuestieDB loaded for the Horde places it (data/quests/Horde)",
    );
  },
);
