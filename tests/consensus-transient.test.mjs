// consensus.mjs failed page fetches by tools/web.mjs failureClass: a transient failure (5xx, 429, network, challenge
// page) is tried again on the next run; a permanent one (404, ...) waits RETRY_DAYS unless the quest's inputs change.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { RETRY_DAYS, areaMap, runConsensus } from '../tools/consensus.mjs';
import { fetchPage } from '../tools/web.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'consensus');
const fixture = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');
const questieRows = JSON.parse(readFileSync(join(dir, 'questie-quests.json'), 'utf8')).quests;
const WH = 'https://www.wowhead.com/forever';
const QUEST = `${WH}/quest=33`;
const PAGES = { 'https://nether.wowhead.com/forever/tooltip/quest/33': 'wowhead-tooltip-33.txt' };
const at = (day) => new Date(Date.UTC(2026, 11, 4) + day * 86400000).toISOString();

/** runConsensus deps for quest 33 whose quest page fetch fails with `code`; `net` lists every network fetch. */
function harness({ day, code, cache = new Set() }) {
  const net = [];
  return {
    net,
    deps: {
      questIds: [33],
      questie: new Map(questieRows.map((q) => [q.id, q])),
      questieVersion: '1.1.10',
      areas: areaMap(fixture('questie-zones.lua')),
      now: () => at(day),
      cached: (url) => cache.has(url),
      read: async (url) => {
        if (cache.has(url)) return { via: 'cache', text: `url: ${url}\n\n${fixture(PAGES[url])}` };
        net.push(url);
        if (url === QUEST)
          throw Object.assign(new Error(`${url}: HTTP ${code.slice(5)}`), { code });
        cache.add(url);
        return { via: 'plain', text: `url: ${url}\n\n${fixture(PAGES[url])}` };
      },
    },
  };
}

for (const [code, nextDay, retried] of [
  ['HTTP_503', 1, true],
  ['HTTP_429', 1, true],
  ['HTTP_404', 1, false],
  ['HTTP_404', RETRY_DAYS, true],
]) {
  test(`a quest page that failed with ${code} is ${retried ? '' : 'not '}tried again ${nextDay} day(s) later`, async () => {
    const first = harness({ day: 0, code });
    const a = await runConsensus(first.deps);
    assert.equal(
      a.state[33].failed['quest=33'].code,
      code,
      'the record keeps the failure code its class comes from',
    );
    const next = harness({
      day: nextDay,
      code,
      cache: new Set(['https://nether.wowhead.com/forever/tooltip/quest/33']),
    });
    const b = await runConsensus({ ...next.deps, state: a.state });
    assert.deepEqual(next.net, retried ? [QUEST] : []);
    if (!retried)
      assert.ok(b.lines.some((l) => l.includes(`page=${QUEST} reason="failed ${at(0)}`)));
  });
}

test('a quest page whose firecrawl command never ran is tried again on the next run', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-consensus-web-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  let scrapes = 0;
  const run = (day, state) => {
    const { deps } = harness({ day, code: 'HTTP_404' });
    const read = (url) =>
      url === QUEST
        ? fetchPage(url, {
            cacheRoot: join(dir, 'cache'),
            rawCacheRoot: join(dir, 'raw'),
            ledgerPath: join(dir, 'refresh.json'),
            now: () => new Date(at(day)),
            retries: 0,
            raw: true,
            maxAgeDays: 0,
            limits: { floor: 0 },
            plain: async () => ({ status: 403, text: '' }),
            remainingCredits: async () => 500,
            firecrawl: async () => {
              scrapes += 1;
              throw Object.assign(new Error('firecrawl CLI not found'), { reached: false });
            },
          })
        : deps.read(url);
    return runConsensus({ ...deps, read, state });
  };
  const first = await run(0, {});
  await run(1, first.state);
  assert.equal(scrapes, 2);
});

test('the tooltip max age and the fresh set: a gated day asks only for tooltips the Forever pipeline saw change', async () => {
  const TIP = 'https://nether.wowhead.com/forever/tooltip/quest/33';
  const reads = [];
  const deps = (day, extra) => ({
    ...harness({ day, code: 'HTTP_404' }).deps,
    cached: () => true,
    read: async (url, { maxAgeDays }) => {
      if (url === TIP) reads.push(maxAgeDays);
      return {
        via: 'cache',
        text: `url: ${url}\n\n${url === TIP ? fixture('wowhead-tooltip-33.txt') : fixture('wowhead-quest-33.html')}`,
      };
    },
    ...extra,
  });
  await runConsensus(deps(1, {}));
  await runConsensus(deps(1, { tooltipMaxAgeDays: 7 }));
  await runConsensus(deps(1, { tooltipMaxAgeDays: 7, tooltipFresh: new Set([33]) }));
  assert.deepEqual(reads, [1, 7, 0]);
});
