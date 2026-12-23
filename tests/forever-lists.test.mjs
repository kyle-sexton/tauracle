// tools/forever/lists.mjs against a fake Wowhead NPC list that applies the id filter the way the live site was seen to
// (2026-12-04: `filter=37:37;2:5;1:1000` listed ids 3-999 and no note; `filter=37;2;260000` listed ids >= 260000 with
// "1,649 NPCs found (1,000 displayed)"; a sent `id >= 0` was dropped from the page's activeFilters). The fake lists at most 1,000 rows in a popularity-like order and states the
// total in the note, as the real page does. Expected totals and id sets come from the fake's own id universe.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { CAP, collectType, listFetcher, runLists } from '../tools/forever/lists.mjs';

const range = (a, b) => Array.from({ length: b - a + 1 }, (_, i) => a + i);
/** 2,600 ids: a dense classic block and a sparse block far above it, like Wowhead's 1-30000 and 2xxxxx NPC ids. */
const UNIVERSE = [...range(1, 1500), ...range(200000, 201099)];

function fakeWowhead(ids, { statedTotal, ignoreFilter = false } = {}) {
  return (url) => {
    const u = new URL(url);
    const filter = u.searchParams.get('filter');
    const active = [];
    if (filter && !ignoreFilter) {
      const [cr, crs, crv] = filter.split(';').map((p) => p.split(':').map(Number));
      cr.forEach((id, i) => {
        if (!(crs[i] === 2 && crv[i] === 0)) active.push({ id, select: crs[i], value: crv[i] });
      });
    }
    const match = ids.filter((id) =>
      active.every((f) => (f.select === 2 ? id >= f.value : f.select === 5 ? id < f.value : true)),
    );
    const shown = [...match]
      .sort((a, b) => ((b * 7919) % 10007) - ((a * 7919) % 10007))
      .slice(0, 1000)
      .map((id) => ({
        id,
        name: `NPC ${id}`,
        minlevel: 1,
        maxlevel: 2,
        location: [12],
        envChange: { status: 'new', labels: [], lines: [] },
        popularity: id % 97,
      }));
    const total = active.length || statedTotal === undefined ? match.length : statedTotal;
    const capped =
      total > 1000
        ? {
            _truncated: 1,
            note: `${total.toLocaleString('en-US')} NPCs found (1,000 displayed) - Try filtering your results`,
          }
        : {};
    return (
      `<script>Filter.init(${JSON.stringify({ page: 'npcs', activeFilters: active })});</script>\n` +
      `<script>new Listview(${JSON.stringify({ ...capped, id: 'npcs', template: 'npc', data: shown }).slice(0, -1)},"extraCols":[Listview.extraCols.popularity]});</script>`
    );
  };
}

const direct = (site) => async (url) => ({ html: site(url), via: 'firecrawl' });

test('a capped list is split by id range until every slice is under the cap, and the slices add up to the shown total', async () => {
  const result = await collectType('npc', {
    fetchList: direct(fakeWowhead(UNIVERSE)),
    log: () => {},
  });
  assert.equal(result.expected, 2600);
  assert.ok(result.leaves.length > 1);
  for (const leaf of result.leaves)
    assert.ok(leaf.total < CAP, `slice ${leaf.lo}-${leaf.hi} lists ${leaf.total}`);
  assert.equal(
    result.leaves.reduce((n, l) => n + l.total, 0),
    2600,
  );
  assert.deepEqual(
    [...result.rows.keys()].sort((a, b) => a - b),
    UNIVERSE,
  );
  assert.equal(result.leaves[0].lo, 0);
  assert.equal(
    result.leaves.at(-1).hi,
    null,
    'the last slice is open-ended, so ids above every sample are still listed',
  );
  result.leaves.slice(1).forEach((l, i) => {
    assert.equal(l.lo, result.leaves[i].hi, 'slices tile the id space without gaps or overlaps');
  });
});

test('a shown total the slices do not reach is recorded as a gap, not hidden', async () => {
  const result = await collectType('npc', {
    fetchList: direct(fakeWowhead(UNIVERSE, { statedTotal: 2601 })),
    log: () => {},
  });
  assert.equal(result.expected, 2601);
  assert.equal(result.rows.size, 2600);
  assert.equal(result.gap, 1);
});

test('a capped list with no id filter keeps the rows it shows and records the failure', async () => {
  const site = (url) => fakeWowhead(UNIVERSE)(url).replace('"id":"npcs"', '"id":"zones"');
  const result = await collectType('zone', { fetchList: direct(site), log: () => {} });
  assert.deepEqual(
    result.failed.map((f) => f.code),
    ['NO_ID_FILTER'],
  );
  assert.deepEqual([result.leaves.length, result.rows.size, result.gap], [1, 1000, 1600]);
});

test('a site that ignores the id filter stops the type instead of collecting the same rows again', async () => {
  await assert.rejects(
    collectType('npc', {
      fetchList: direct(fakeWowhead(UNIVERSE, { ignoreFilter: true })),
      log: () => {},
    }),
    (e) => e.code === 'FILTER_MISMATCH',
  );
});

/** fetchPage options over temp dirs: every plain request is refused (as www.wowhead.com does), firecrawl serves the fake. */
function webOptions(root, site, clock) {
  const calls = { firecrawl: 0 };
  return {
    calls,
    opts: {
      cacheRoot: join(root, 'md'),
      rawCacheRoot: join(root, 'raw'),
      ledgerPath: join(root, 'refresh.json'),
      now: () => new Date(clock.t),
      limits: { dailyCap: null, researchBudget: null, floor: 0, failureRetryDays: 7, hosts: {} },
      plain: async () => ({ status: 403, text: 'Forbidden' }),
      firecrawl: async (url) => {
        calls.firecrawl += 1;
        return site(url);
      },
      remainingCredits: async () => 1e6,
    },
  };
}

test('a killed run resumes from the page cache without spending a credit twice, and a same-day rerun spends none', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'forever-lists-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const clock = { t: Date.parse('2026-12-04T03:00:00Z') };
  const site = fakeWowhead(UNIVERSE);

  const single = webOptions(join(root, 'single'), site, clock);
  await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...single.opts, maxAgeDays: 7 }, { max: 100 }),
    outDir: join(root, 'single-out'),
    now: single.opts.now,
    log: () => {},
  });
  const fullCost = single.calls.firecrawl;

  const web = webOptions(join(root, 'web'), site, clock);
  const out = join(root, 'out');
  const first = await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 2 }),
    outDir: out,
    now: web.opts.now,
    log: () => {},
  });
  assert.equal(first.stopped, 'BUDGET');
  assert.equal(web.calls.firecrawl, 2);
  const second = await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 100 }),
    outDir: out,
    now: web.opts.now,
    log: () => {},
  });
  assert.equal(second.stopped, null);
  assert.equal(
    web.calls.firecrawl,
    fullCost,
    'the two runs together cost what one uninterrupted run costs',
  );
  const jsonl = readFileSync(join(out, 'out', 'wowhead-list', 'npc.jsonl'), 'utf8');

  await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 100 }),
    outDir: out,
    now: web.opts.now,
    log: () => {},
  });
  assert.equal(web.calls.firecrawl, fullCost, 'the rerun reads every page from the cache');
  assert.equal(
    readFileSync(join(out, 'out', 'wowhead-list', 'npc.jsonl'), 'utf8'),
    jsonl,
    'same input bytes, same output bytes',
  );

  const lines = jsonl
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.equal(lines.length, 2600);
  assert.deepEqual(
    lines.map((r) => r.id),
    UNIVERSE,
    'sorted by id ascending',
  );
  assert.deepEqual(lines[0], {
    id: 1,
    type: 'npc',
    source: 'wowhead-list',
    fields: { name: 'NPC 1', level: 2, minLevel: 1, zoneIds: [12], envChange: 'new' },
    hash: lines[0].hash,
  });
  const manifest = JSON.parse(
    readFileSync(join(out, 'out', 'wowhead-list', 'manifest.json'), 'utf8'),
  );
  assert.equal(manifest.source, 'wowhead-list');
  assert.deepEqual(
    [manifest.types.npc.expected, manifest.types.npc.collected, manifest.types.npc.missingCount],
    [2600, 2600, 0],
  );
});

test('a budget spent before the first page stops the run cleanly and writes nothing', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'forever-lists-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const web = webOptions(join(root, 'web'), fakeWowhead(UNIVERSE), {
    t: Date.parse('2026-12-04T03:00:00Z'),
  });
  const result = await runLists({
    types: ['npc', 'quest'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 0 }),
    outDir: join(root, 'out'),
    now: web.opts.now,
    log: () => {},
  });
  assert.deepEqual(
    [
      result.stopped,
      web.calls.firecrawl,
      existsSync(join(root, 'out', 'out', 'wowhead-list', 'npc.jsonl')),
    ],
    ['BUDGET', 0, false],
  );
});

test('a refresh past the cache age refetches the root and the stored slices, not slices cut from the new sample', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'forever-lists-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const clock = { t: Date.parse('2026-12-04T03:00:00Z') };
  const universe = { ids: UNIVERSE };
  const web = webOptions(join(root, 'web'), (url) => fakeWowhead(universe.ids)(url), clock);
  const urls = [];
  const firecrawl = web.opts.firecrawl;
  web.opts.firecrawl = async (url) => {
    urls.push(url);
    return firecrawl(url);
  };
  const out = join(root, 'out');
  await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 100 }),
    outDir: out,
    now: web.opts.now,
    log: () => {},
  });
  const leafUrls = JSON.parse(
    readFileSync(join(out, 'state', 'wowhead-list.json'), 'utf8'),
  ).types.npc.leaves.map(([lo, hi]) =>
    hi === null
      ? `https://www.wowhead.com/forever/npcs?filter=37;2;${lo}`
      : lo === 0
        ? `https://www.wowhead.com/forever/npcs?filter=37;5;${hi}`
        : `https://www.wowhead.com/forever/npcs?filter=37:37;2:5;${lo}:${hi}`,
  );
  assert.ok(leafUrls.length > 1);

  clock.t += 8 * 86400000;
  universe.ids = [...UNIVERSE, ...range(201100, 201199)];
  urls.length = 0;
  const second = await runLists({
    types: ['npc'],
    fetchList: listFetcher({ ...web.opts, maxAgeDays: 7 }, { max: 100 }),
    outDir: out,
    now: web.opts.now,
    log: () => {},
  });
  assert.deepEqual(urls, ['https://www.wowhead.com/forever/npcs', ...leafUrls]);
  assert.deepEqual(
    [second.types.npc.expected, second.types.npc.rows.size, second.types.npc.gap],
    [2700, 2700, 0],
  );
});
