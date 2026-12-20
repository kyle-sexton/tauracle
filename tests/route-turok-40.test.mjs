import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readForeverFacts } from '../tools/route.mjs';
import { clientMaps } from './client-maps.mjs';
import { formatStep, lastTracked, missing, recordedDone, TUROK, walk } from './route-walk/run.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const state = JSON.parse(readFileSync(TUROK, 'utf8'));

const ARROW_YARDS = 40;
const STORE_MAP_SHARE = 0.02;
const ZONE_LEVELS_ABOVE = 5;
const MOVING_GIVER = {
  5821: {
    kind: 'accept',
    why: 'Bodyguard for Hire: Cork Gizelton walks the Gizelton caravan path, and the arrow follows the path',
  },
  5943: { kind: 'accept', why: 'Gizelton Caravan: Rigger Gizelton walks the same path' },
  1431: {
    kind: 'accept',
    why: 'Alliance Relations: Craven Drok walks the Drag, and the arrow follows the path',
  },
};
const MEASURED_CROSSINGS = 13;

function questData() {
  const dir = join(root, 'data/quests/Horde');
  const out = new Map();
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(dir, f), 'utf8')).quests ?? [])
      if (!out.has(q.id)) out.set(q.id, q);
  }
  return out;
}

/** The class quests of each chain whose last quest teaches a spell: { spell -> Set<questId> }, prerequisites followed. */
function abilityChains(quests, facts) {
  const out = new Map();
  for (const [id, fact] of facts.quests) {
    const q = quests.get(id);
    if (
      !fact.ability ||
      !q?.classes ||
      !(Math.floor(q.classes / 1024) % 2) ||
      !(!q.races || Math.floor(q.races / 32) % 2)
    )
      continue;
    const chain = new Set();
    const walkBack = (qid) => {
      const p = quests.get(qid);
      if (!p?.classes || chain.has(qid)) return;
      chain.add(qid);
      for (const pre of [...(p.preQuestSingle ?? []), ...(p.preQuestGroup ?? [])]) walkBack(pre);
    };
    walkBack(id);
    for (const t of fact.teaches) out.set(Number(String(t).replace('spell:', '')), chain);
  }
  return out;
}

/** Each store NPC's spawns, map percent: npcId -> [{ uiMapId, x, y }]. */
function storeSpawns() {
  const out = new Map();
  for (const line of readFileSync(join(root, 'data/forever/store/npc.jsonl'), 'utf8').split('\n')) {
    if (!line) continue;
    const r = JSON.parse(line);
    out.set(r.id, r.fields?.spawns ?? []);
  }
  return out;
}

const skip = missing.length
  ? `runs on the locally built Tauracle_Data, Generated/Plan.lua and Tauracle_RouteHorde Route.lua and Aggregate.lua (git-ignored); rebuild them: node tools/data.mjs, tools/plan.mjs, tools/route.mjs, tools/route.mjs --aggregate (missing ${missing.join(', ')})`
  : false;

const HUNT = { opener: 6383, opens: [2, 23, 24, 247] };

test(
  'route: Turok (Tauren druid, 28) walks from his saved state to 40 without a done, abandoned, grey, dead or misdirected step',
  skipIf(skip),
  async (t) => {
    const { steps, inferred } = await walk(state, { to: 40 });
    t.diagnostic(
      `done recorded ${recordedDone(state).length}, counted done before his RestedXP mark in guides of levels ${lastTracked(state)}-${state.journalFromLevel} ${inferred.length} (UNVERIFIED: his saves record no turn-ins between RestedXP's tracking and the Journal)`,
    );
    t.diagnostic(`first 15: ${steps.slice(0, 15).map(formatStep).join('\n')}`);
    const done = new Set(recordedDone(state));
    const abandoned = new Set(state.abandoned);

    await t.test('the route runs to 40: no error, no end, no step he cannot act on', () => {
      assert.deepEqual(
        steps.filter((s) => s.error || s.ended).map((s) => s.error ?? `ended at ${s.level}`),
        [],
      );
      assert.deepEqual(
        steps.filter((s) => s.stuck).map((s) => `${s.id} at ${s.level}`),
        [],
      );
      assert.equal(steps.at(-1).level, 39, 'the last step is taken at 39, on the way to 40');
    });

    await t.test(
      "the walk stands on the client's own maps and works the amounts the quest log asks",
      () => {
        assert.deepEqual(
          clientMaps().maps[1413].slice(0, 2).map(Math.round),
          [10133, 6756],
          'The Barrens in yards',
        );
        assert.deepEqual(
          steps.filter((s) => s.aim && !s.placed).map((s) => `${s.id} @${s.aim.uiMapId}`),
          [],
          'every arrow has a place in the world',
        );
        const needs = Object.fromEntries(
          steps.filter((s) => s.need).map((s) => [s.questId, s.need]),
        );
        assert.deepEqual(
          [605, 185, 187].map((q) => needs[q]),
          [10, 10, 10],
          'Singing Crystal Shards and the tigers of two Tiger Masteries',
        );
      },
    );

    await t.test('no accept of a quest he turned in, abandoned, or outlevelled (grey)', () => {
      const accepts = steps.filter((s) => s.kind === 'accept');
      assert.ok(accepts.length > 50, `the walk accepts quests (${accepts.length})`);
      assert.deepEqual(
        accepts.filter((s) => done.has(s.questId)).map((s) => s.questId),
        [],
      );
      assert.deepEqual(
        accepts.filter((s) => abandoned.has(s.questId) || s.abandoned).map((s) => s.questId),
        [],
      );
      assert.deepEqual(
        accepts.filter((s) => s.grey).map((s) => `${s.questId} [${s.questLevel}] at ${s.level}`),
        [],
      );
      assert.deepEqual(
        accepts.filter((s) => s.waits).map((s) => s.questId),
        [],
        'every accept shown can be taken',
      );
    });

    await t.test(
      'no accept of a quest his log or turn-ins show he has been past: 1150 in his log follows Test of Faith, 5064 turned in follows Pacify the Centaur',
      () => {
        assert.ok(
          state.log.some((q) => q.id === 1150) && done.has(5064),
          'his saves hold both later quests',
        );
        assert.deepEqual(
          steps
            .filter((s) => [1149, 4841].includes(s.questId))
            .map((s) => `${s.kind} ${s.questId}`),
          [],
        );
      },
    );

    await t.test(
      'no druid class quest teaching a spell he knows, or one a spell he knows replaces (Abolish Poison over Cure Poison)',
      async () => {
        const chains = abilityChains(
          questData(),
          await readForeverFacts(join(root, 'data/forever/store')),
        );
        const known = new Set([
          ...state.spells,
          ...state.superseded.filter(([, by]) => state.spells.includes(by)).map(([spell]) => spell),
        ]);
        const sent = [...known].flatMap((spell) => [...(chains.get(spell) ?? [])]);
        assert.ok(
          chains.get(8946)?.has(6128),
          'Gathering the Cure (6128) is in the Cure Poison chain',
        );
        assert.ok(
          state.log.some((q) => q.id === 6128) && known.has(8946),
          'his log holds Gathering the Cure, and Abolish Poison replaces Cure Poison',
        );
        for (const spell of [5487, 1066, 768])
          assert.ok(
            known.has(spell) && chains.get(spell)?.size,
            `he knows spell ${spell} and a chain teaches it`,
          );
        assert.deepEqual(
          steps
            .filter((s) => sent.includes(s.questId))
            .map((s) => `${s.id} ${s.kind} ${s.questId}`),
          [],
        );
      },
    );

    await t.test(
      'each accept and turn-in arrow lands within 40 yards of a spawn the quest port gives its giver or taker, and on a store spawn of that NPC',
      () => {
        const measured = steps.filter((s) => s.kind === 'accept' || s.kind === 'turnin');
        assert.ok(measured.length > 100, `arrows measured (${measured.length})`);
        assert.deepEqual(
          measured.filter((s) => s.toNpc == null).map((s) => `${s.id} ${s.kind} ${s.questId}`),
          [],
          'the data places the NPC',
        );
        const moving = (s) =>
          MOVING_GIVER[s.questId]?.kind === s.kind && s.toPath != null && s.toPath <= ARROW_YARDS;
        const far = measured.filter((s) => s.toNpc > ARROW_YARDS && !moving(s));
        assert.deepEqual(
          far.map(
            (s) => `${s.id} ${s.kind} ${s.questId} ${Math.round(s.toNpc)} yd from ${s.aim?.name}`,
          ),
          [],
        );
        const spawns = storeSpawns();
        const offStore = measured.filter(
          (s) =>
            s.aim &&
            s.npcIds?.length &&
            !moving(s) &&
            !s.npcIds.some((id) =>
              (spawns.get(id) ?? []).some(
                (p) =>
                  p.uiMapId === s.aim.uiMapId &&
                  Math.hypot(p.x / 100 - s.aim.x, p.y / 100 - s.aim.y) <= STORE_MAP_SHARE,
              ),
            ),
        );
        assert.deepEqual(
          offStore.map(
            (s) =>
              `${s.id} ${s.kind} ${s.questId} ${s.aim.name} @${s.aim.uiMapId}:${s.aim.x},${s.aim.y}`,
          ),
          [],
          'the arrow stands on a store spawn of the NPC',
        );
      },
    );

    await t.test(
      'Singing Blue Shards (605) are taken from the basilisks near his level, not from the ones of 41',
      () => {
        const hunts = steps.filter((s) => s.questId === 605 && s.kind === 'complete');
        const spawns = storeSpawns();
        const near = (ids, aim) =>
          ids.some((id) =>
            (spawns.get(id) ?? []).some(
              (p) =>
                p.uiMapId === aim.uiMapId &&
                Math.hypot(p.x / 100 - aim.x, p.y / 100 - aim.y) <= STORE_MAP_SHARE,
            ),
          );
        assert.ok(hunts.length > 0);
        assert.deepEqual(
          hunts
            .filter((s) => !near([688, 689], s.aim))
            .map((s) => `${s.aim.name} ${s.aim.x},${s.aim.y} at ${s.level}`),
          [],
          'Stone Maw (31-32) or Crystal Spine Basilisk (34-35)',
        );
      },
    );

    await t.test('no quest step in a zone that opens far above him, such as Silithus at 35', () => {
      const high = steps.filter((s) => s.questId && s.zoneMin > s.level + ZONE_LEVELS_ABOVE);
      assert.deepEqual(
        high.map((s) => `${s.id} ${s.kind} ${s.questId} in ${s.zone} (${s.zoneMin}) at ${s.level}`),
        [],
      );
      assert.ok(
        steps.some((s) => s.questId && s.zoneMin > s.level),
        'some steps lead to zones a few levels up',
      );
    });

    t.diagnostic(
      `threat-held accepts shown (the objectives wait): ${steps
        .filter((s) => s.kind === 'accept' && typeof s.held === 'number')
        .map((s) => `${s.questId}@${s.level}->${s.held}`)
        .join(' ')}`,
    );
    const crossings = steps.filter((s) => s.crossing && s.level >= 30);
    t.diagnostic(
      `continent crossings from 30: ${crossings.map((s) => `${s.id}@${s.level}`).join(' ')}`,
    );

    await t.test(
      `from 30 to 40 he crosses between continents at most ${MEASURED_CROSSINGS} times (a pin at the count measured on the client's maps with each quest's full amounts, not a derived bound)`,
      () => {
        assert.ok(
          crossings.length <= MEASURED_CROSSINGS,
          `${crossings.length} crossings, pinned at ${MEASURED_CROSSINGS}: lower the pin when the route crosses less; ${crossings.map((s) => `${s.id}@${s.level}`).join(' ')}`,
        );
      },
    );

    await t.test(
      'the walk leaves no quest in his log to go grey: no on-the-way stop Port.Priority offers (D46) is at grey work',
      () => {
        assert.deepEqual(
          steps.filter((s) => s.greyWork).map((s) => `${s.questId}@${s.level}`),
          [],
        );
      },
    );
  },
);

test(
  "route: Turok's walk with no quest counted done by the route itself takes no done, abandoned, grey or waiting accept from his mark on",
  skipIf(skip),
  async (t) => {
    const { steps, inferred } = await walk(state, { to: 40, doneBeforeMark: false });
    assert.deepEqual(inferred, [], 'only the quests his saves record count as done');
    const done = new Set(recordedDone(state));
    const abandoned = new Set(state.abandoned);
    const after = steps.filter((s) => !s.beforeMark);
    t.diagnostic(`steps ${steps.length}, before his mark ${steps.length - after.length}`);
    assert.deepEqual(
      steps
        .filter((s) => s.error || s.ended || s.stuck)
        .map((s) => s.error ?? `${s.id} at ${s.level}`),
      [],
    );
    const accepts = after.filter((s) => s.kind === 'accept');
    assert.ok(accepts.length > 50, `accepts from the mark on (${accepts.length})`);
    assert.deepEqual(
      accepts
        .filter(
          (s) =>
            done.has(s.questId) ||
            abandoned.has(s.questId) ||
            s.abandoned ||
            (s.grey && s.questId !== HUNT.opener) ||
            s.waits,
        )
        .map((s) => `${s.id} ${s.questId} at ${s.level}`),
      [],
    );
    assert.deepEqual(
      accepts.filter((s) => s.questId === HUNT.opener).map((s) => s.grey),
      [true],
      'The Ashenvale Hunt is taken once, though grey',
    );
    const paid = new Map(
      after.filter((s) => s.kind === 'turnin').map((s) => [s.questId, s.reward]),
    );
    assert.deepEqual(
      HUNT.opens.filter((q) => !(paid.get(q) > 0)),
      [],
      'every quest the Hunt opens is handed in for experience',
    );
    const bear = accepts.find((s) => s.questId === 23);
    assert.match(
      bear.careful ?? '',
      /Wandering Protector \(level 35 elite\).* where Ursangous roams/,
      'the elite where Ursangous roams is named',
    );
  },
);

const WORTH_HERE = `
local ns = __addon_ns
local route = ns.Facade.Route
route.lastId, route.current = false, nil
local cur = route:Refresh()
local ctx = route:Context()
__after = { shown = cur and cur.value.id, worth = {} }
for _, q in ipairs(ns.ClientApi.QuestLogIds()) do
  local w, why = route:Worth(q, ctx, cur)
  __after.worth[tostring(q)] = { w = w == true, pay = why and why.perMinute, bar = why and why.bar }
end`;

const ZORAMGAR = { uiMapId: 1440, x: 0.118, y: 0.346 };

test(
  "route: on Turok's save at 29 at Zoram'gar Outpost, where no mobs live, grinding counts at QUESTS_FIRST of the even-mob rate: The Glowing Shard (6981) is on his way and King of the Foulweald (6621) is not",
  skipIf(skip),
  async (t) => {
    const at29 = {
      ...JSON.parse(readFileSync(join(root, 'tests/fixtures/route/turok-29-state.json'), 'utf8')),
      at: ZORAMGAR,
    };
    const { after } = await walk(at29, { to: 30, limit: 0, after: WORTH_HERE });
    const { 6981: shard, 6621: king } = after.worth;
    t.diagnostic(
      `shown ${after.shown}; 6981 ${JSON.stringify(shard)}; 6621 ${JSON.stringify(king)}`,
    );
    assert.equal(shard.w, true, `6981 pays ${shard.pay} a minute against ${shard.bar}`);
    assert.equal(king.w, false, `6621 pays ${king.pay} a minute against ${king.bar}`);
  },
);
