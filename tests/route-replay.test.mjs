// The route replay: every compiled route step of each faction (addon/Tauracle_Route<Faction>/Route.lua, written by
// node tools/route.mjs) through the real step frame, arrow and route stops, in wasmoon with the game faked
// (tests/route-replay/replay.lua, run by tests/route-replay/run.mjs). The compiled route, the vendored zone table and
// travel data, and the QuestieDB copy are machine-local (git-ignored): a faction whose files are missing is skipped,
// saying which. Each invariant is one assertion per faction, with its count and the first steps that break it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { at, missingFor, questieIds, replayFaction } from './route-replay/run.mjs';

// A check whose failures wait on an owner decision: reported as a todo with its count, not failed. Key: check name.
const PENDING = {
  'progress: the route ends with a step left to do':
    'owner decision: a quest a later step names again (accepted early) moves the route past the open steps between (Port.Upcoming mark)',
};
// Checks that wait on something the replay must meet at least once (stats.runs), when its data is there.
const RUNS = ['crossing', 'flight path stop', 'ghost'];

const show = (c) => `${c.count} step(s), first: ${JSON.stringify(c.examples, null, 1)}`;

for (const faction of ['Alliance', 'Horde']) {
  const missing = missingFor(faction);
  test(`route replay: ${faction}`, { skip: missing.length ? `missing ${missing.join(', ')} (node tools/route.mjs, node tools/vendor.mjs)` : false }, async (t) => {
    const { result, wanted, taken, questie, ms } = await replayFaction(faction);
    const s = result.stats;
    t.diagnostic(`steps=${s.steps} rendered=${s.rendered} walks=${s.contexts} walked=${s.walked} reached=${s.reached} inserted=${s.inserted ?? 0} plans=${JSON.stringify(s.plans)} unfitMaps=${JSON.stringify(s.unfit)} questie=${questie ? Object.keys(questie.quests).length : 'none'} ms=${ms} phases=${JSON.stringify(s.ms)} runs=${JSON.stringify(s.runs)} unnamed=${s.unnamed ?? 0} flights=${s.flights}`);

    await t.test('the replay reaches the steps and plans every travel leg kind', () => {
      assert.ok(s.rendered === s.steps, `rendered ${s.rendered} of ${s.steps}`);
      assert.ok(s.walked > 0, 'the walk reached no step');
      for (const kind of ['step', 'crossing', 'dock', 'flight', 'cave', 'corpse']) assert.ok((s.plans[kind] ?? 0) > 0, `no ${kind} plan in ${JSON.stringify(s.plans)}`);
    });
    await t.test('the checks that wait on a crossing, a flight path stop, a ghost or a turn-in stop ran', () => {
      for (const name of [...RUNS, ...(questie ? ['turn-in stop'] : [])]) assert.ok((s.runs[name] ?? 0) > 0, `${name} never ran: ${JSON.stringify(s.runs)}`);
    });
    for (const [name, c] of Object.entries(result.checks).sort()) {
      await t.test(name, PENDING[name] && c.count ? { todo: `${PENDING[name]}: ${show(c)}` } : {}, () => assert.equal(c.count, 0, show(c)));
    }
    const toc = at('addon/Tauracle_QuestieDB/Tauracle_QuestieDB.toc');
    await t.test('every quest the route takes or hands in is in QuestieDB', { skip: existsSync(toc) ? false : 'no QuestieDB copy (node tools/vendor.mjs)' }, () => {
      const known = questieIds(toc);
      // Objectives and guards may name a quest Forever lacks (an author's typo, another era's quest): never open, they hold nothing.
      t.diagnostic(`other quest ids not in QuestieDB (objectives, guards): ${JSON.stringify(wanted.filter((id) => !known.has(id) && !taken.includes(id)))}`);
      assert.deepEqual(taken.filter((id) => !known.has(id)), []);
    });
  });
}
