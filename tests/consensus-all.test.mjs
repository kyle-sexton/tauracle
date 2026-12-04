// consensus.mjs --all: every QuestieDB quest plus the route and the game record, progress lines, and a run that
// resumes after a kill without reading a cached page again.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { allQuestIds, areaMap, runConsensus, stableJson } from '../tools/consensus.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'consensus');
const fixture = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');
const questieRows = JSON.parse(readFileSync(join(dir, 'questie-quests.json'), 'utf8')).quests;
const areas = areaMap(fixture('questie-zones.lua'));
const WH = 'https://www.wowhead.com/forever';

const PAGES = {
  'https://nether.wowhead.com/forever/tooltip/quest/30': 'wowhead-tooltip-30.txt',
  'https://nether.wowhead.com/forever/tooltip/quest/33': 'wowhead-tooltip-33.txt',
  [`${WH}/quest=30`]: 'wowhead-quest-30.html',
  [`${WH}/quest=33`]: 'wowhead-quest-33.html',
  [`${WH}/item=15882`]: 'wowhead-item-15882.html',
  [`${WH}/item=750`]: 'wowhead-item-750.html',
  [`${WH}/object=177844`]: 'wowhead-object-177844.html',
};

/**
 * runConsensus deps over a cache the test owns, kept as tools/web.mjs fetchPage keeps its disk cache: a read is served
 * from the cache while the entry is younger than maxAgeDays (0 always fetches), else it is fetched (a Wowhead page
 * through Firecrawl, one credit; a tooltip plainly) and cached on `day`. `net` records each fetch as
 * `<url> ok|failed`; `reads` records every read as `<url> <maxAgeDays>`.
 */
function harness({ cache = new Map(), day = 0, ...rest } = {}) {
  const reads = [];
  const net = [];
  const deps = {
    questIds: [30, 33],
    questie: new Map(questieRows.map((q) => [q.id, q])),
    questieVersion: '1.1.10',
    areas,
    cached: (url) => cache.has(url),
    read: async (url, { maxAgeDays }) => {
      reads.push(`${url} ${maxAgeDays}`);
      const text = (name) => `url: ${url}
fetchedAt: 2026-12-04T01:50:46.575Z
via: x

${fixture(name)}`;
      if (cache.has(url) && day - cache.get(url) < maxAgeDays) return { via: 'cache', text: text(PAGES[url]) };
      net.push(`${url} ${PAGES[url] ? 'ok' : 'failed'}`);
      if (!PAGES[url]) throw new Error('no fixture');
      cache.set(url, day);
      return { via: url.includes('/tooltip/') ? 'plain' : 'firecrawl', text: text(PAGES[url]) };
    },
    ...rest,
  };
  return { deps, reads, net, cache };
}
const ok = (net) => net.filter((n) => n.endsWith(' ok')).map((n) => n.slice(0, -3));
const isTooltip = (url) => url.includes('/tooltip/');
/** Fetches of a url the cache already held: what a resumed or repeated run must never spend. */
const refetchedFrom = (net, cachedBefore) => net.map((n) => n.split(' ')[0]).filter((u) => cachedBefore.has(u));

test('allQuestIds: every QuestieDB quest, the route and the game record, once each, ascending', () => {
  const questie = new Map([[900, {}], [30, {}], [33, {}]]);
  assert.deepEqual(allQuestIds({ questie, route: [33, 7, 30], observed: { 12: {}, 900: {} } }), [7, 12, 30, 33, 900]);
});

test('a progress line every 50 quests and one at the end: done/total, pages read, credits spent', async () => {
  const progress = [];
  const ids = Array.from({ length: 120 }, (_, i) => 1000 + i);
  await runConsensus({ ...harness().deps, questIds: ids, progress: (l) => progress.push(l) });
  assert.deepEqual(progress, [
    'progress done=50/120 pages=0 credits=0',
    'progress done=100/120 pages=0 credits=0',
    'progress done=120/120 pages=0 credits=0',
  ]);
});

test('progress counts the pages fetched and the credits they cost', async () => {
  const progress = [];
  const h = harness();
  await runConsensus({ ...h.deps, every: 1, progress: (l) => progress.push(l) });
  const pages = ok(h.net).filter((u) => !isTooltip(u)).length;
  assert.ok(pages > 0, 'the empty cache makes the run fetch pages');
  assert.equal(progress.length, 2);
  assert.match(progress[0], /^progress done=1\/2 pages=\d+ credits=\d+$/);
  assert.equal(progress[1], `progress done=2/2 pages=${pages} credits=${pages}`, 'tooltips are fetched plainly and cost no credit');
});

test('an --all rerun after a completed run: zero page fetches the same day, one tooltip per quest the next', async () => {
  const first = harness();
  const a = await runConsensus({ ...first.deps, merge: true });
  const firstTooltips = ok(first.net).filter(isTooltip);
  assert.deepEqual(firstTooltips, ['https://nether.wowhead.com/forever/tooltip/quest/30', 'https://nether.wowhead.com/forever/tooltip/quest/33'], 'one tooltip fetch per quest');
  const cachedBefore = new Set(first.cache.keys());

  const sameDay = harness({ cache: first.cache });
  const progress = [];
  const b = await runConsensus({ ...sameDay.deps, state: a.state, existing: a.overrides, merge: true, progress: (l) => progress.push(l) });
  assert.deepEqual(ok(sameDay.net), [], 'nothing is fetched: every page and tooltip comes from the cache');
  assert.deepEqual(refetchedFrom(sameDay.net, cachedBefore), []);
  const failedFirst = first.net.filter((n) => n.endsWith(' failed'));
  assert.ok(sameDay.net.every((n) => failedFirst.includes(n)), `only pages whose fetch failed are tried again: ${sameDay.net}`);
  assert.equal(progress.at(-1), 'progress done=2/2 pages=0 credits=0');
  assert.ok(b.lines.some((l) => l.startsWith('quest=30 page=cached ')) && b.lines.some((l) => l.startsWith('quest=33 page=cached ')));
  assert.equal(stableJson(b.overrides), stableJson(a.overrides));

  const nextDay = harness({ cache: first.cache, day: 1 });
  const c = await runConsensus({ ...nextDay.deps, state: b.state, existing: b.overrides, merge: true });
  assert.deepEqual(ok(nextDay.net), firstTooltips, 'the next day refreshes each tooltip once and reads no page');
  assert.equal(stableJson(c.overrides), stableJson(a.overrides));
});

test('killed after the first checkpoint, the rerun keeps what was written and fetches nothing it cached', async () => {
  const disk = {};
  const killed = new Error('killed');
  const first = harness();
  await assert.rejects(runConsensus({
    ...first.deps, merge: true, every: 1,
    checkpoint: ({ overrides, state }) => {
      disk.overrides = stableJson(overrides);
      disk.state = stableJson(state);
      throw killed;
    },
  }), killed);
  const written = JSON.parse(disk.overrides);
  assert.deepEqual(Object.keys(written), ['30'], 'quest 30 was decided and written before the kill');
  assert.deepEqual(Object.keys(JSON.parse(disk.state)), ['30']);
  assert.ok(ok(first.net).includes(`${WH}/quest=30`) && !ok(first.net).includes(`${WH}/quest=33`));
  const cachedBefore = new Set(first.cache.keys());

  const again = harness({ cache: first.cache });
  const checkpoints = [];
  const r = await runConsensus({
    ...again.deps, merge: true, every: 1, state: JSON.parse(disk.state), existing: written,
    checkpoint: ({ overrides }) => checkpoints.push(Object.keys(overrides)),
  });
  assert.deepEqual(refetchedFrom(again.net, cachedBefore), [], 'nothing cached before the kill is fetched again');
  assert.ok(ok(again.net).includes(`${WH}/quest=33`), 'the quest the kill cut off is fetched');
  assert.deepEqual(checkpoints, [['30'], ['30', '33']]);
  assert.deepEqual(r.overrides[30], written[30]);

  const clean = await runConsensus(harness().deps);
  assert.equal(stableJson(r.overrides), stableJson(clean.overrides), 'the resumed run ends where an unbroken run does');
});
