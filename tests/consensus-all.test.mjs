// consensus.mjs --all: every QuestieDB quest plus the route and the game record, progress lines, a run that resumes
// after a kill without reading a cached page again, failed fetches retried only after 7 days or on changed inputs,
// and overrides that a page it could not read never deletes or shrinks.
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
const DAY = 86400000;
const T0 = Date.UTC(2026, 11, 4);
const at = (day) => new Date(T0 + day * DAY).toISOString();

const PAGES = {
  'https://nether.wowhead.com/forever/tooltip/quest/30': 'wowhead-tooltip-30.txt',
  'https://nether.wowhead.com/forever/tooltip/quest/33': 'wowhead-tooltip-33.txt',
  [`${WH}/quest=30`]: 'wowhead-quest-30.html',
  [`${WH}/quest=33`]: 'wowhead-quest-33.html',
  [`${WH}/item=15882`]: 'wowhead-item-15882.html',
  [`${WH}/item=750`]: 'wowhead-item-750.html',
  [`${WH}/object=177844`]: 'wowhead-object-177844.html',
};
/** The pages quest 30's run tries and the fixtures lack: each fetch of them fails with 'no fixture'. */
const MISSING_30 = [`${WH}/item=15883`, `${WH}/item=15885`, `${WH}/object=177790`];

/**
 * runConsensus deps over a cache the test owns, kept as tools/web.mjs fetchPage keeps its disk cache: a read is served
 * from the cache while the entry is younger than maxAgeDays (0 always fetches), else it is fetched (a Wowhead page
 * through Firecrawl, one credit; a tooltip plainly) and cached on `day`, which is also the run's clock. `net` records
 * each fetch as `<url> ok|failed`; `pages` overrides the fixture map.
 */
function harness({
  cache = new Map(),
  day = 0,
  pages = PAGES,
  error = 'no fixture',
  ...rest
} = {}) {
  const net = [];
  const deps = {
    questIds: [30, 33],
    questie: new Map(questieRows.map((q) => [q.id, q])),
    questieVersion: '1.1.10',
    areas,
    now: () => at(day),
    cached: (url) => cache.has(url),
    read: async (url, { maxAgeDays }) => {
      const text = () =>
        `url: ${url}\nfetchedAt: 2026-12-04T01:50:46.575Z\nvia: x\n\n${fixture(pages[url])}`;
      if (cache.has(url) && day - cache.get(url) < maxAgeDays)
        return { via: 'cache', text: text() };
      net.push(`${url} ${pages[url] ? 'ok' : 'failed'}`);
      if (!pages[url]) throw new Error(error);
      cache.set(url, day);
      return { via: url.includes('/tooltip/') ? 'plain' : 'firecrawl', text: text() };
    },
    ...rest,
  };
  return { deps, net, cache };
}
const ok = (net) => net.filter((n) => n.endsWith(' ok')).map((n) => n.slice(0, -3));
const failed = (net) => net.filter((n) => n.endsWith(' failed')).map((n) => n.slice(0, -7));
const isTooltip = (url) => url.includes('/tooltip/');
/** Fetches of a url the cache already held: what a resumed or repeated run must never spend. */
const refetchedFrom = (net, cachedBefore) =>
  net.map((n) => n.split(' ')[0]).filter((u) => cachedBefore.has(u));
const fake = (tag) => ({
  objectives: {
    value: [{ kind: 'item', id: 1, name: tag }],
    source: 'wowhead',
    url: 'u',
    checkedAt: 't',
    others: {},
  },
});

test('allQuestIds: every QuestieDB quest, the route and the game record, once each, ascending', () => {
  const questie = new Map([
    [900, {}],
    [30, {}],
    [33, {}],
  ]);
  assert.deepEqual(
    allQuestIds({ questie, route: [33, 7, 30], observed: { 12: {}, 900: {} } }),
    [7, 12, 30, 33, 900],
  );
});

test('a progress line every 50 quests and one at the end: done/total, pages read, credits spent, failed fetches', async () => {
  const progress = [];
  const ids = Array.from({ length: 120 }, (_, i) => 1000 + i);
  await runConsensus({ ...harness().deps, questIds: ids, progress: (l) => progress.push(l) });
  assert.deepEqual(
    progress,
    [
      'progress done=50/120 pages=0 credits=0 failed=50',
      'progress done=100/120 pages=0 credits=0 failed=100',
      'progress done=120/120 pages=0 credits=0 failed=120',
    ],
    'each quest has no fixture page, so each quest page fetch fails once',
  );
});

test('progress and done count the pages fetched, the credits they cost and the fetches that failed', async () => {
  const progress = [];
  const h = harness();
  const r = await runConsensus({ ...h.deps, every: 1, progress: (l) => progress.push(l) });
  const pages = ok(h.net).filter((u) => !isTooltip(u)).length;
  assert.ok(pages > 0, 'the empty cache makes the run fetch pages');
  assert.deepEqual(failed(h.net).sort(), MISSING_30, 'each missing page is tried once in the run');
  assert.equal(progress.length, 2);
  assert.match(progress[0], /^progress done=1\/2 pages=\d+ credits=\d+ failed=3$/);
  assert.equal(
    progress[1],
    `progress done=2/2 pages=${pages} credits=${pages} failed=3`,
    'tooltips are fetched plainly and cost no credit',
  );
  assert.equal(r.lines.at(-1), `done quests=2 overrides=2 pages=${pages} failed=3 code=0`);
});

test('an --all rerun after a completed run: no fetch the same day, one tooltip per quest the next', async () => {
  const first = harness();
  const a = await runConsensus({ ...first.deps, merge: true });
  const firstTooltips = ok(first.net).filter(isTooltip);
  assert.deepEqual(
    firstTooltips,
    [
      'https://nether.wowhead.com/forever/tooltip/quest/30',
      'https://nether.wowhead.com/forever/tooltip/quest/33',
    ],
    'one tooltip fetch per quest',
  );

  const sameDay = harness({ cache: first.cache });
  const progress = [];
  const b = await runConsensus({
    ...sameDay.deps,
    state: a.state,
    existing: a.overrides,
    merge: true,
    progress: (l) => progress.push(l),
  });
  assert.deepEqual(
    sameDay.net,
    [],
    'nothing is fetched: pages and tooltips come from the cache, failed pages wait',
  );
  assert.equal(progress.at(-1), 'progress done=2/2 pages=0 credits=0 failed=0');
  assert.ok(
    b.lines.some((l) => l.startsWith('quest=30 page=cached ')) &&
      b.lines.some((l) => l.startsWith('quest=33 page=cached ')),
  );
  assert.equal(stableJson(b.overrides), stableJson(a.overrides));

  const nextDay = harness({ cache: first.cache, day: 1 });
  const c = await runConsensus({
    ...nextDay.deps,
    state: b.state,
    existing: b.overrides,
    merge: true,
  });
  assert.deepEqual(
    nextDay.net.map((n) => n.slice(0, -3)),
    firstTooltips,
    'the next day refreshes each tooltip once and fetches nothing else',
  );
  assert.equal(stableJson(c.overrides), stableJson(a.overrides));
});

test('a failed page fetch is recorded in checked.json with its time, its reason and the quest inputs', async () => {
  const r = await runConsensus(harness().deps);
  const inputs = { tooltipHash: r.state[30].tooltipHash, questieVersion: '1.1.10' };
  assert.match(inputs.tooltipHash, /^[0-9a-f]{16}$/);
  assert.deepEqual(
    r.state[30].failed,
    Object.fromEntries(
      MISSING_30.map((u) => [
        u.slice(WH.length + 1),
        { at: at(0), reason: 'no fixture', ...inputs },
      ]),
    ),
  );
  assert.equal(r.state[33].failed, undefined, 'quest 33 read every page');
});

test('a quest page that never read is tried again when the tooltip changes, not before', async () => {
  const pages = { ...PAGES };
  delete pages[`${WH}/quest=33`];
  const a = await runConsensus({ ...harness({ pages }).deps, questIds: [33] });
  assert.equal(a.state[33].tooltipHash, undefined, 'no page read, so no checked inputs');
  const quiet = harness({ pages, day: 1 });
  await runConsensus({ ...quiet.deps, questIds: [33], state: a.state });
  assert.deepEqual(failed(quiet.net), [], 'same tooltip: waits');
  const record = a.state[33].failed['quest=33'];
  const edited = { 33: { failed: { 'quest=33': { ...record, tooltipHash: '0000000000000000' } } } };
  const moved = harness({ pages, day: 1 });
  await runConsensus({ ...moved.deps, questIds: [33], state: edited });
  assert.deepEqual(failed(moved.net), [`${WH}/quest=33`], 'a different tooltip: tried again');
});

const RETRY = [
  ['six days later the failed pages are not tried', 6, (s) => s, []],
  ['seven days later they are tried again', 7, (s) => s, MISSING_30],
  [
    'a changed tooltip retries them at once',
    1,
    (s) => ({ ...s, 30: { ...s[30], tooltipHash: '0000000000000000' } }),
    MISSING_30,
  ],
];
for (const [name, day, edit, expected] of RETRY) {
  test(`failed pages: ${name}`, async () => {
    const first = harness();
    const a = await runConsensus({ ...first.deps, questIds: [30] });
    const h = harness({ cache: first.cache, day });
    const r = await runConsensus({
      ...h.deps,
      questIds: [30],
      state: edit(a.state),
      existing: a.overrides,
      merge: true,
    });
    assert.deepEqual(failed(h.net).sort(), expected);
    const record = r.state[30].failed['object=177790'];
    assert.equal(
      record.at,
      expected.length ? at(day) : at(0),
      'a retry that fails again restamps the record',
    );
    if (!expected.length)
      assert.ok(
        r.lines.some((l) =>
          l.startsWith(
            `quest=30 skipped source=wowhead page=${WH}/object=177790 reason="failed ${at(0)}`,
          ),
        ),
      );
  });
}

test('a page that reads on retry leaves the failed record', async () => {
  const first = harness();
  const a = await runConsensus({ ...first.deps, questIds: [30] });
  const h = harness({
    cache: first.cache,
    day: 7,
    pages: { ...PAGES, [`${WH}/object=177790`]: 'wowhead-object-177844.html' },
  });
  const r = await runConsensus({
    ...h.deps,
    questIds: [30],
    state: a.state,
    existing: a.overrides,
    merge: true,
  });
  assert.ok(ok(h.net).includes(`${WH}/object=177790`));
  assert.deepEqual(Object.keys(r.state[30].failed).sort(), ['item=15883', 'item=15885']);
});

test('a read stopped by --cache-only or the page budget is no failed fetch: nothing is recorded', async () => {
  const cacheOnly = await runConsensus(
    harness({ error: 'not cached (--cache-only or --dry-run reads no network)' }).deps,
  );
  assert.equal(cacheOnly.state[30]?.failed, undefined);
  assert.equal(cacheOnly.lines.at(-1).includes(' failed=0 '), true);
  const budget = await runConsensus({ ...harness().deps, maxPages: 0 });
  assert.equal(budget.state[30]?.failed, undefined);
  const plain = await runConsensus(harness().deps);
  assert.ok(plain.state[30].failed, 'the same quest records failures when the fetch itself fails');
});

test('a read stopped by another run holding the ledger lock (tools/web.mjs withLock) is no failed fetch: nothing is recorded', async () => {
  const r = await runConsensus(
    harness({ error: 'could not take X:\\work\\data\\refresh.json.lock' }).deps,
  );
  assert.equal(r.state[30]?.failed, undefined);
  assert.ok(r.lines.at(-1).includes(' failed=0 '));
});

for (const [name, error, reason] of [
  [
    'a Windows path',
    "ENOENT: no such file or directory, open 'X:\\work\\cache\\page.html'",
    "ENOENT: no such file or directory, open 'page.html'",
  ],
  [
    'a POSIX path',
    'EACCES: permission denied, open /srv/work/cache/page.html',
    'EACCES: permission denied, open page.html',
  ],
  [
    'a page url, cut to the page',
    'https://www.wowhead.com/forever/item=15883: HTTP 404',
    'item=15883: HTTP 404',
  ],
]) {
  test(`a failure record keeps no machine path: ${name}`, async () => {
    const r = await runConsensus({ ...harness({ error }).deps, questIds: [30] });
    assert.equal(r.state[30].failed['item=15883'].reason, reason);
  });
}

const UNREAD = [
  [
    'the quest page is not cached under --cache-only',
    { questIds: [30, 33] },
    { error: 'not cached (--cache-only or --dry-run reads no network)', pages: {} },
  ],
  ['the page budget is spent', { questIds: [30, 33], maxPages: 0 }, {}],
  ['the quest page fetch fails', { questIds: [30, 33] }, { pages: {} }],
];
for (const [name, run, h] of UNREAD) {
  for (const merge of [false, true]) {
    test(`an existing override stays unchanged when ${name} (${merge ? 'merge' : 'full'} run)`, async () => {
      const existing = { 30: fake('thirty'), 33: fake('thirty-three') };
      const r = await runConsensus({ ...harness(h).deps, ...run, existing, merge });
      assert.deepEqual(r.overrides, existing);
    });
  }
}

test('a --quest merge keeps an override its unreadable page would have dropped', async () => {
  const existing = { 30: fake('thirty'), 7: fake('seven') };
  const r = await runConsensus({
    ...harness({ pages: {} }).deps,
    questIds: [30],
    existing,
    merge: true,
  });
  assert.deepEqual(r.overrides, existing);
});

test('a quest whose every page reads replaces its override; one with a page it could not read keeps its own', async () => {
  const existing = { 30: fake('thirty'), 33: fake('thirty-three') };
  const r = await runConsensus({ ...harness().deps, existing });
  assert.deepEqual(r.overrides[30], existing[30], 'quest 30 could not read three pages');
  assert.deepEqual(
    Object.keys(r.overrides[33]),
    ['itemSource:750'],
    'quest 33 read every page, so the old objectives go',
  );
});

test('a quest with no prior override takes what a partial read decided', async () => {
  const r = await runConsensus(harness().deps);
  assert.equal(r.overrides[30].objectives.source, 'wowhead');
});

test('killed after the first checkpoint, the rerun keeps what was written and fetches nothing it cached', async () => {
  const disk = {};
  const killed = new Error('killed');
  const first = harness();
  await assert.rejects(
    runConsensus({
      ...first.deps,
      merge: true,
      every: 1,
      checkpoint: ({ overrides, state }) => {
        disk.overrides = stableJson(overrides);
        disk.state = stableJson(state);
        throw killed;
      },
    }),
    killed,
  );
  const written = JSON.parse(disk.overrides);
  assert.deepEqual(
    Object.keys(written),
    ['30'],
    'quest 30 was decided and written before the kill',
  );
  assert.deepEqual(Object.keys(JSON.parse(disk.state)), ['30']);
  assert.ok(ok(first.net).includes(`${WH}/quest=30`) && !ok(first.net).includes(`${WH}/quest=33`));
  const cachedBefore = new Set(first.cache.keys());

  const again = harness({ cache: first.cache });
  const checkpoints = [];
  const r = await runConsensus({
    ...again.deps,
    merge: true,
    every: 1,
    state: JSON.parse(disk.state),
    existing: written,
    checkpoint: ({ overrides }) => checkpoints.push(Object.keys(overrides)),
  });
  assert.deepEqual(
    refetchedFrom(again.net, cachedBefore),
    [],
    'nothing cached before the kill is fetched again',
  );
  assert.deepEqual(failed(again.net), [], 'the failed pages recorded before the kill wait');
  assert.ok(ok(again.net).includes(`${WH}/quest=33`), 'the quest the kill cut off is fetched');
  assert.deepEqual(checkpoints, [['30'], ['30', '33']]);
  assert.deepEqual(r.overrides[30], written[30]);

  const clean = await runConsensus(harness().deps);
  assert.equal(
    stableJson(r.overrides),
    stableJson(clean.overrides),
    'the resumed run ends where an unbroken run does',
  );
});
