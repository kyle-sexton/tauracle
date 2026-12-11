import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { aggregateGuides, defaultFrames } from '../tools/route-audit.mjs';
import { ALL_STARTS, benchFaction } from '../tools/route-bench.mjs';
import { readForeverFacts } from '../tools/route.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const frames = defaultFrames();
const NEED = ['Tauracle_Data/Quests.lua', 'Tauracle/Generated/Plan.lua', 'Tauracle_RouteHorde/Aggregate.lua', 'Tauracle_RouteAlliance/Aggregate.lua']
  .map((f) => join(addonRoot, f)).concat([join(STORE, 'quest.jsonl'), join(STORE, 'spell.jsonl')]).filter((f) => !existsSync(f));
const noData = frames ? (NEED.length ? `missing ${NEED.join(', ')} (node tools/data.mjs, tools/plan.mjs, tools/route.mjs --aggregate)` : false) : 'missing the db2 UiMap tables (node tools/forever/db2.mjs)';

const ALLOWED_MISSES = [];

const fits = (filter, race, cls) => !filter || filter.split(/\s+/).every((term) => term.replace(/[()]/g, '').split('/')
  .some((w) => w.toUpperCase() === cls || (w === 'Undead' ? 'Scourge' : w) === race));

for (const faction of ['Horde', 'Alliance']) {
  test(`on real data, every ${faction} start's aggregate walk turns in a class quest for each ability its class quests teach, 1-30 and 30-60`, { skip: noData }, async () => {
    const facts = await readForeverFacts(STORE);
    const accepts = (await aggregateGuides(faction)).flatMap((g) => g.steps.filter((s) => s.elements[0].kind === 'accept' && facts.quests.get(s.elements[0].questId)?.ability)
      .map((s) => ({ quest: s.elements[0].questId, from: g.from, filter: s.filter, min: s.guards.find((x) => x.kind === 'minlevel')?.level ?? 1 })));
    assert.ok(accepts.length > 40, `${faction} routes its ability class quests (${accepts.length})`);
    const missed = [];
    for (const [from, to] of [[1, 30], [30, 60]]) {
      for (const run of await benchFaction(faction, { frames, starts: ALL_STARTS[faction], sources: ['aggregate'], from, to })) {
        const turnedIn = new Set(run.trace.filter((t) => t.kind === 'turnin').map((t) => t.questId));
        const lessons = new Map();
        for (const a of accepts) {
          if (a.from < from || a.from >= to || a.min >= to || !fits(a.filter, run.race, run.class)) continue;
          const lesson = facts.quests.get(a.quest).teaches.join(',');
          lessons.set(lesson, [...(lessons.get(lesson) ?? []), a.quest]);
        }
        for (const [lesson, quests] of lessons) {
          if (!quests.some((q) => turnedIn.has(q))) missed.push(`${faction} ${run.race} ${run.class} ${from}-${to} ${lesson} (${quests.join('/')})`);
        }
      }
    }
    assert.deepEqual(missed.sort(), ALLOWED_MISSES.filter((line) => line.startsWith(`${faction} `)).sort());
  });
}
