// tools/forever/tooltips.mjs build gate: with the client build and an entity's Wowhead list hash unchanged since the
// last full re-check (younger than 7 days), a cached tooltip is not asked for again; a changed list hash or a new id is
// always fetched; a build change, a 7-day-old full re-check or --full re-checks every id conditionally.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { runTooltips } from '../tools/forever/tooltips.mjs';

const NETHER = 'https://nether.wowhead.com/forever/tooltip';
const DAY = 86400000;
const body = (id, v = 1) =>
  JSON.stringify({
    name: `Npc ${id} v${v}`,
    tooltip: `<table><tr><td><b class="q">Npc ${id} v${v}</b></td></tr><tr><td>Level 5 Beast (Normal)</td></tr></table>`,
  });

function sandbox(t, ids) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-tooltip-gate-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  let time = Date.parse('2026-12-04T12:00:00Z');
  const pages = Object.fromEntries(ids.map((id) => [`${NETHER}/npc/${id}`, body(id)]));
  const calls = [];
  const lines = [];
  const plain = async (url, init = {}) => {
    calls.push({ url, conditional: Boolean(init.headers?.['If-None-Match']) });
    const text = pages[url];
    if (text === undefined) return { status: 404, text: '{}' };
    const etag = `W/"${createHash('sha256').update(text).digest('hex').slice(0, 8)}:71091"`;
    if (init.headers?.['If-None-Match'] === etag) return { status: 304, text: '', etag };
    return { status: 200, text, etag };
  };
  const run = (opts) =>
    runTooltips({
      types: ['npc'],
      web: {
        cacheRoot: join(dir, 'raw'),
        rawCacheRoot: join(dir, 'raw', '.raw'),
        ledgerPath: join(dir, 'refresh.json'),
        now: () => new Date(time),
        plain,
        limits: {},
      },
      outRoot: join(dir, 'out'),
      statePath: join(dir, 'state', 'wowhead-tooltip.json'),
      clock: () => time,
      sleep: async (ms) => {
        time += ms;
      },
      log: (line) => lines.push(line),
      ...opts,
    });
  const records = () =>
    readFileSync(join(dir, 'out', 'wowhead-tooltip', 'npc.jsonl'), 'utf8')
      .trim()
      .split('\n')
      .map((l) => JSON.parse(l));
  return {
    calls,
    lines,
    run,
    pages,
    records,
    advanceDays: (d) => {
      time += d * DAY;
    },
  };
}

const IDS = [1, 2, 3, 4];
const inputs = (hashes) => ({
  npc: {
    ids: Object.keys(hashes).map(Number),
    from: 'wowhead-list',
    listHashes: new Map(Object.entries(hashes).map(([k, v]) => [Number(k), v])),
  },
});

test('the next day, same build and list: no request, the same records, counted as skipped-unchanged', async (t) => {
  const s = sandbox(t, IDS);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: '1.60.1.71091' });
  const first = s.records();
  assert.equal(s.calls.length, 4);
  s.advanceDays(1);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: '1.60.1.71091' });
  assert.equal(s.calls.length, 4, 'no tooltip request on an unchanged day');
  assert.deepEqual(s.records(), first);
  assert.match(s.lines.at(-1), /requests=0\b.*mode=gated skipped-unchanged=4 checked=0 new=0/);
});

test('a changed list hash and a new id are fetched; the rest are not', async (t) => {
  const s = sandbox(t, [...IDS, 5]);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B1' });
  s.advanceDays(1);
  s.pages[`${NETHER}/npc/2`] = body(2, 2);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b2', 3: 'c', 4: 'd', 5: 'e' }), build: 'B1' });
  assert.deepEqual(
    s.calls
      .slice(4)
      .map((c) => c.url)
      .sort(),
    [`${NETHER}/npc/2`, `${NETHER}/npc/5`],
  );
  assert.equal(s.records().find((r) => r.id === 2).fields.name, 'Npc 2 v2');
  assert.match(s.lines.at(-1), /requests=2\b.*mode=gated skipped-unchanged=3 checked=1 new=1/);
});

test('a build change re-checks every id with conditional requests', async (t) => {
  const s = sandbox(t, IDS);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B1' });
  s.advanceDays(1);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B2' });
  const next = s.calls.slice(4);
  assert.equal(next.length, 4);
  assert.ok(
    next.every((c) => c.conditional),
    'every re-check sends its ETag',
  );
  assert.match(s.lines.at(-1), /mode=full skipped-unchanged=0 checked=4 new=0/);
  s.advanceDays(1);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B2' });
  assert.equal(s.calls.length, 8, 'the day after the full re-check is gated again');
});

test('a full re-check older than 7 days, or --full, re-checks every id', async (t) => {
  const s = sandbox(t, IDS);
  const same = () => s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B1' });
  await same();
  s.advanceDays(6);
  await same();
  assert.equal(s.calls.length, 4, 'six days after the full re-check: gated');
  s.advanceDays(1.5);
  await same();
  assert.equal(s.calls.length, 8, 'past seven days: full');
  s.advanceDays(1);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }), build: 'B1', full: true });
  assert.equal(s.calls.length, 12, '--full forces it');
});

test('an id that failed (404) is no known tooltip: it is asked again once its failure window allows, never skipped as unchanged', async (t) => {
  const s = sandbox(t, [1]);
  await s.run({ inputs: inputs({ 1: 'a', 9: 'z' }), build: 'B1' });
  s.advanceDays(8);
  await s.run({ inputs: inputs({ 1: 'a', 9: 'z' }), build: 'B1' });
  s.advanceDays(1);
  const before = s.calls.length;
  s.pages[`${NETHER}/npc/9`] = body(9);
  await s.run({ inputs: inputs({ 1: 'a', 9: 'z' }), build: 'B1' });
  assert.deepEqual(
    s.calls.slice(before).map((c) => c.url),
    [],
    'the 404 waits out its window (web.mjs failureRetryDays)',
  );
  assert.match(s.lines.at(-1), /skipped-unchanged=1 checked=0 new=1/);
});

test('without a known build every run is a full re-check (the old behaviour)', async (t) => {
  const s = sandbox(t, IDS);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }) });
  s.advanceDays(2);
  await s.run({ inputs: inputs({ 1: 'a', 2: 'b', 3: 'c', 4: 'd' }) });
  assert.equal(s.calls.length, 8);
});

test('an unchanged id whose record is lost comes from the cache; a tooltip that does not parse is a failure', async (t) => {
  const s = sandbox(t, [1, 2]);
  const first = await s.run({ inputs: inputs({ 1: 'a' }), build: 'B1' });
  assert.deepEqual(first.counts.npc.touched, [1]);
  const [kept] = s.records();
  await s.run({ inputs: inputs({}), build: 'B1' });
  s.pages[`${NETHER}/npc/2`] = '{}';
  s.advanceDays(1);
  const next = await s.run({ inputs: inputs({ 1: 'a', 2: 'b' }), build: 'B1' });
  assert.equal(s.calls.length, 2, 'only the new id is asked for');
  assert.deepEqual(s.records(), [kept]);
  assert.deepEqual(next.types.npc.failed, [{ id: 2, code: 'PARSE' }]);
  assert.deepEqual([next.types.npc.missing, next.types.npc.missingCount], [[2], 1]);
  assert.deepEqual(next.counts.npc.touched, [2]);
  assert.match(s.lines.at(-1), /via=cache:1,plain:1 .*skipped-unchanged=1 checked=0 new=1/);
});
