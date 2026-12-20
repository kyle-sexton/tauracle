import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import {
  checkDue,
  formatCheck,
  promote,
  readLedger,
  record,
  refreshResearch,
  researchTargets,
} from '../tools/refresh.mjs';
import { pickResearch, readPlanFile, writePlan } from '../tools/plan.mjs';
import { compileRoutes, guideHash } from '../tools/route.mjs';
import { webLimits } from '../tools/web.mjs';
import { textHash } from '../tools/guide-text.mjs';

const root = join(import.meta.dirname, '..');
const feral = JSON.parse(readFileSync(join(root, 'data', 'research', 'druid-feral.json'), 'utf8'));
const SPEC = {
  classId: 11,
  specId: 2,
  scaleName: 'Feral (Damage)',
  research: 'data/research/druid-feral.json',
  leveling: true,
  tab: 2,
  primaryForTab: true,
};

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

/** A checkout in a temp folder: installed source addons, one spec's research, an empty ledger. */
function sandbox(t, { asOf = '2026-11-19', now = '2026-11-19T12:00:00Z' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-refresh-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), { ...feral, asOf });
  const clock = { at: new Date(now) };
  const ctx = {
    addonsDir: join(dir, 'AddOns'),
    ledgerPath: join(dir, 'data', 'refresh.json'),
    specsPath: join(dir, 'data', 'specs.json'),
    repo: dir,
    liveDir: join(dir, 'data', 'live', 'research'),
    cacheRoot: join(dir, 'data', 'web-cache'),
    now: () => clock.at,
  };
  return { dir, ctx, clock };
}

const bumpToc = (ctx, addon, toc, version) => {
  const path = join(ctx.addonsDir, addon, toc);
  write(path, readFileSync(path, 'utf8').replace(/^## Version: .*$/m, `## Version: ${version}`));
};

test('a fresh record and fresh research give due=none and the hours since the last run', async (t) => {
  const { ctx, clock } = sandbox(t);
  await record(ctx);
  clock.at = new Date('2026-11-19T15:30:00Z');
  const result = checkDue(ctx);
  assert.deepEqual(result.due, []);
  assert.equal(formatCheck(result)[0], 'due=none stale=3');
});

test('with no record yet every check is due and stale is never', (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-17' });
  const result = checkDue(ctx);
  assert.deepEqual(result.due, ['sources', 'route', 'research']);
  assert.match(formatCheck(result)[0], /^due=sources,route,research stale=never$/);
});

test('a changed TOC version of an installed source gives due=sources and names it', async (t) => {
  const { ctx } = sandbox(t);
  await record(ctx);
  bumpToc(ctx, 'Pawn', 'Pawn.toc', '2.14.5');
  const result = checkDue(ctx);
  assert.deepEqual(result.due, ['sources']);
  assert.ok(formatCheck(result).includes('source=Pawn recorded=2.14.4 installed=2.14.5'));
});

test('a changed guide file gives due=route, and the hash is the one route.mjs compiles', async (t) => {
  const { ctx } = sandbox(t);
  await record(ctx);
  const rxp = join(ctx.addonsDir, 'RXPGuides');
  assert.equal(guideHash(rxp).hash, compileRoutes(rxp).report.hash);
  const guide = join(rxp, 'Guides', 'forever', 'Horde-1-12_Mulgore.lua');
  write(guide, `${readFileSync(guide, 'utf8')}\n-- edited`);
  assert.deepEqual(checkDue(ctx).due, ['route']);
});

test('research older than 24 hours is due once a day: --record marks the attempt, the next day it is due again', async (t) => {
  const { ctx, clock } = sandbox(t, { asOf: '2026-11-18' });
  assert.ok(checkDue(ctx).due.includes('research'));
  await record(ctx);
  assert.deepEqual(checkDue(ctx).due, []);
  clock.at = new Date('2026-11-20T01:00:00Z');
  assert.deepEqual(checkDue(ctx).due, ['research']);
});

test('--record writes lastRun, the sources, the guide hash and each spec, and keeps the credit ledger', async (t) => {
  const { ctx } = sandbox(t);
  write(ctx.ledgerPath, { web: { day: '2026-11-19', creditsToday: 3 } });
  await record(ctx);
  const ledger = readLedger(ctx.ledgerPath);
  assert.equal(ledger.lastRun, '2026-11-19T12:00:00.000Z');
  assert.deepEqual(ledger.web, { day: '2026-11-19', creditsToday: 3 });
  assert.deepEqual(
    ledger.sources.find((s) => s.id === 'Pawn'),
    { id: 'Pawn', version: '2.14.4', changed: true },
  );
  assert.equal(ledger.rxp.version, '4.11.35');
  assert.equal(ledger.rxp.hash, guideHash(join(ctx.addonsDir, 'RXPGuides')).hash);
  assert.deepEqual(ledger.specs, [
    { classId: 11, specId: 2, asOf: '2026-11-19', lastAttempt: null },
  ]);
  await record(ctx);
  assert.equal(readLedger(ctx.ledgerPath).sources.find((s) => s.id === 'Pawn').changed, false);
});

test('plan.mjs takes the live research when its asOf is newer or the same, and the tracked one when the live is older', (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-19' });
  assert.equal(pickResearch(SPEC, ctx).from, 'tracked');
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-18' });
  assert.equal(pickResearch(SPEC, ctx).from, 'tracked');
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-19' });
  assert.equal(pickResearch(SPEC, ctx).from, 'live');
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-20' });
  const picked = pickResearch(SPEC, ctx);
  assert.equal(picked.from, 'live');
  assert.equal(picked.research.asOf, '2026-11-20');
});

test('plan.mjs writes refreshedAt, and refuses a plan built from older research than the one on disk', async (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-19' });
  const dest = join(ctx.repo, 'addon', 'Tauracle', 'Generated', 'Plan.lua');
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-20' });
  const first = await writePlan({ ...ctx, dest });
  assert.deepEqual(first.refused, []);
  const disk = await readPlanFile(dest);
  assert.equal(disk.refreshedAt, '2026-11-19T12:00:00.000Z');
  assert.deepEqual(disk.researchAsOf, { '11:2': '2026-11-20' });
  rmSync(join(ctx.liveDir, 'druid-feral.json'));
  const before = readFileSync(dest, 'utf8');
  const second = await writePlan({ ...ctx, dest, now: () => new Date('2026-11-19T13:00:00Z') });
  assert.deepEqual(second.refused, ['class=11 spec=2 disk=2026-11-20 new=2026-11-19']);
  assert.equal(readFileSync(dest, 'utf8'), before);
  assert.equal(existsSync(`${dest}.tmp`), false);
});

test('--promote copies live research newer than or changed from the tracked file, and nothing else', async (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-19' });
  assert.deepEqual(promote(ctx), []);
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-18', talents: [] });
  assert.deepEqual(promote(ctx), []);
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-20' });
  assert.deepEqual(promote(ctx), ['data/research/druid-feral.json']);
  assert.equal(JSON.parse(readFileSync(join(ctx.repo, SPEC.research), 'utf8')).asOf, '2026-11-20');
  assert.equal(
    existsSync(join(ctx.liveDir, 'druid-feral.json')),
    false,
    'the promoted live copy is moved, so it never shadows a later tracked edit',
  );
  assert.deepEqual(promote(ctx), []);
});

test('--promote drops a live copy identical to the tracked file, and keeps an older one', async (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-19' });
  write(join(ctx.liveDir, 'druid-feral.json'), readFileSync(join(ctx.repo, SPEC.research), 'utf8'));
  assert.deepEqual(promote(ctx), []);
  assert.equal(existsSync(join(ctx.liveDir, 'druid-feral.json')), false);
  write(join(ctx.liveDir, 'druid-feral.json'), { ...feral, asOf: '2026-11-18' });
  promote(ctx);
  assert.equal(existsSync(join(ctx.liveDir, 'druid-feral.json')), true);
});

const cached = (ctx, url, via, fetchedAt, body = 'old') => {
  const u = new URL(url);
  const name = `${(u.pathname + u.search).replace(/[^A-Za-z0-9=._-]+/g, '_').replace(/^_+|_+$/g, '') || 'index'}.md`;
  write(
    join(ctx.cacheRoot, u.hostname, name),
    `url: ${url}\nfetchedAt: ${fetchedAt}\nvia: ${via}\n\n${body}`,
  );
};

/** Research with one plain source and three firecrawl-only sources of different ages. */
function researchSandbox(t, ledgerWeb) {
  const s = sandbox(t, { asOf: '2026-11-17' });
  const sources = [
    { id: 'S1', title: 'Plain', url: 'https://www.method.gg/a', forever: true },
    { id: 'S2', title: 'New', url: 'https://www.icy-veins.com/new', forever: true },
    { id: 'S3', title: 'Oldest', url: 'https://www.icy-veins.com/oldest', forever: true },
    { id: 'S4', title: 'Middle', url: 'https://mobalytics.gg/middle', forever: true },
  ];
  write(join(s.ctx.repo, SPEC.research), { ...feral, asOf: '2026-11-17', sources });
  cached(s.ctx, sources[0].url, 'plain', '2026-11-17T00:00:00.000Z');
  cached(s.ctx, sources[1].url, 'firecrawl', '2026-11-18T00:00:00.000Z');
  cached(s.ctx, sources[2].url, 'firecrawl', '2026-11-16T00:00:00.000Z');
  cached(s.ctx, sources[3].url, 'firecrawl', '2026-11-17T00:00:00.000Z');
  if (ledgerWeb) write(s.ctx.ledgerPath, { web: ledgerWeb });
  return s;
}

test('research refresh re-reads plain sources and rotates firecrawl-only sources oldest-first within the daily cap', (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 6, dailyCap: 8 });
  const targets = researchTargets(ctx);
  assert.deepEqual(
    targets.plain.map((x) => x.url),
    ['https://www.method.gg/a'],
  );
  assert.deepEqual(
    targets.rotation.map((x) => x.url),
    ['https://www.icy-veins.com/oldest', 'https://mobalytics.gg/middle'],
  );
  assert.equal(targets.deferred, 1);
});

test('an uncached page on a host every cached page reached through firecrawl joins the rotation first, a mixed host stays plain', (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 0, dailyCap: 8 });
  const r = JSON.parse(readFileSync(join(ctx.repo, SPEC.research), 'utf8'));
  r.sources.push({
    id: 'S5',
    title: 'Uncached',
    url: 'https://www.icy-veins.com/uncached',
    forever: true,
  });
  r.sources.push({ id: 'S6', title: 'Mixed', url: 'https://kami-labs.fr/uncached', forever: true });
  write(join(ctx.repo, SPEC.research), r);
  cached(ctx, 'https://kami-labs.fr/a', 'plain', '2026-11-17T00:00:00.000Z');
  cached(ctx, 'https://kami-labs.fr/b', 'firecrawl', '2026-11-17T00:00:00.000Z');
  const targets = researchTargets(ctx);
  assert.equal(targets.rotation[0].url, 'https://www.icy-veins.com/uncached');
  assert.ok(targets.plain.some((x) => x.url === 'https://kami-labs.fr/uncached'));
});

test('a ledger from an earlier day leaves the whole daily cap for the rotation', (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-18', creditsToday: 8, dailyCap: 8 });
  assert.equal(researchTargets(ctx).rotation.length, 3);
});

test('the planner takes the daily cap from the limits fetchPage uses (ctx.limits), not the cap the ledger last recorded', (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 8, dailyCap: 8 });
  assert.equal(researchTargets(ctx).rotation.length, 0);
  ctx.limits = webLimits({ webLimits: { dailyCap: 1000000 } });
  assert.equal(researchTargets(ctx).rotation.length, 3);
  ctx.limits = { ...ctx.limits, dailyCap: 9 };
  assert.equal(researchTargets(ctx).rotation.length, 1);
});

test('a null daily cap leaves every firecrawl page in the rotation', (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 500, dailyCap: 8 });
  ctx.limits = webLimits({ webLimits: { dailyCap: null } });
  const targets = researchTargets(ctx);
  assert.equal(targets.rotation.length, 3);
  assert.equal(targets.deferred, 0);
});

test('research refresh fetches through web.mjs no older than half a day, so every nightly run reads them, with the daily budget, and reports which pages changed', async (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 7, dailyCap: 8 });
  const calls = [];
  const fetchPage = async (url, opts) => {
    calls.push({ url, maxAgeDays: opts.maxAgeDays, budget: opts.budget });
    const via = url.includes('method.gg') ? 'plain' : 'firecrawl';
    const body = url.includes('oldest') ? 'new text' : 'old';
    cached(ctx, url, via, '2026-11-19T12:00:00.000Z', body);
    return { via, path: 'p', text: '' };
  };
  const results = await refreshResearch(ctx, { fetchPage });
  assert.deepEqual(calls, [
    { url: 'https://www.method.gg/a', maxAgeDays: 0.5, budget: 'daily' },
    { url: 'https://www.icy-veins.com/oldest', maxAgeDays: 0.5, budget: 'daily' },
  ]);
  assert.deepEqual(
    results.map((r) => [r.url, r.via, r.changed]),
    [
      ['https://www.method.gg/a', 'plain', false],
      ['https://www.icy-veins.com/oldest', 'firecrawl', true],
    ],
  );
  assert.deepEqual(results[1].files, ['data/research/druid-feral.json']);
});

test('a refetched page is changed only when its guide text is: other ads and stamps are not, a talent line is', async (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 0, dailyCap: 8 });
  const page = (stamp, ad, talent) =>
    `<html><body><nav>Classes</nav><main><p>Updated ${stamp}</p><div class="ad">${ad}</div><h2>Talents</h2><ol><li>Level 10-14: ${talent}</li></ol></main></body></html>`;
  cached(
    ctx,
    'https://www.method.gg/a',
    'plain',
    '2026-11-17T00:00:00.000Z',
    page('Nov 16, 2026', '<script>ad(1)</script>', 'Ferocity 5/5'),
  );
  cached(
    ctx,
    'https://www.icy-veins.com/oldest',
    'firecrawl',
    '2026-11-16T00:00:00.000Z',
    '# Guide\n\nLast Updated: Nov 15, 2026 (1d ago)\n\n1. Level 10-14: Ferocity 5/5\n',
  );
  const fetchPage = async (url, _opts) => {
    const body = url.includes('method.gg')
      ? page('Nov 19, 2026', '<script>ad(2)</script><iframe src="x"></iframe>', 'Ferocity 5/5')
      : url.includes('oldest')
        ? '# Guide\n\nLast Updated: Nov 18, 2026 (2h ago)\n\n1. Level 10-14: Feral Instinct 5/5\n'
        : 'old';
    const via = url.includes('method.gg') ? 'plain' : 'firecrawl';
    cached(ctx, url, `${via}\ntextHash: ${textHash(body)}`, '2026-11-19T12:00:00.000Z', body);
    return { via, path: 'p', text: '' };
  };
  const results = await refreshResearch(ctx, { fetchPage });
  assert.deepEqual(
    results.map((r) => [r.url, r.changed]),
    [
      ['https://www.method.gg/a', false],
      ['https://www.icy-veins.com/oldest', true],
      ['https://mobalytics.gg/middle', false],
      ['https://www.icy-veins.com/new', false],
    ],
  );
});

test('research refresh stops the rotation when web.mjs refuses a credit, and a dry run fetches nothing', async (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 0, dailyCap: 8 });
  let fetched = 0;
  const fetchPage = async (url) => {
    fetched += 1;
    if (!url.includes('method.gg'))
      throw Object.assign(new Error('daily cap of 8 credits is spent'), { code: 'DAILY_CAP' });
    return { via: 'plain', path: 'p', text: '' };
  };
  const results = await refreshResearch(ctx, { fetchPage });
  assert.equal(fetched, 2);
  assert.equal(results.at(-1).error, 'daily cap of 8 credits is spent');
  fetched = 0;
  const dry = await refreshResearch(ctx, { fetchPage, dryRun: true });
  assert.equal(fetched, 0);
  assert.equal(dry.length, 4);
});

test("one site failing leaves the other sites' pages fetched", async (t) => {
  const { ctx } = researchSandbox(t, { day: '2026-11-19', creditsToday: 0, dailyCap: 8 });
  const fetchPage = async (url) => {
    if (url.includes('icy-veins'))
      throw Object.assign(new Error('firecrawl: HTTP 502 bad gateway'), { code: 'FIRECRAWL' });
    if (url.includes('method.gg')) throw Object.assign(new Error('HTTP 503'), { code: 'HTTP_503' });
    cached(ctx, url, 'firecrawl', '2026-11-19T12:00:00.000Z', 'new text');
    return { via: 'firecrawl', path: 'p', text: '' };
  };
  const results = await refreshResearch(ctx, { fetchPage });
  assert.equal(results.filter((r) => r.error).length, 3);
  assert.deepEqual(
    results.filter((r) => r.changed).map((r) => r.url),
    ['https://mobalytics.gg/middle'],
  );
});

test('a ledger a power cut left unreadable is set aside and the next run starts from an empty one', async (t) => {
  const { ctx } = sandbox(t, { asOf: '2026-11-17' });
  write(ctx.ledgerPath, '\0\0\0');
  assert.deepEqual(checkDue(ctx).due, ['sources', 'route', 'research']);
  assert.equal(readFileSync(`${ctx.ledgerPath}.unreadable`, 'utf8'), '\0\0\0');
  await record(ctx);
  assert.deepEqual(checkDue(ctx).due, []);
});

test('a ledger that cannot be read is not set aside: the read fails and the pending pages stay where they are', (t) => {
  const { ctx } = sandbox(t);
  write(join(ctx.ledgerPath, 'kept'), 'x');
  assert.throws(() => readLedger(ctx.ledgerPath), { code: 'EISDIR' });
  assert.ok(
    existsSync(join(ctx.ledgerPath, 'kept')) && !existsSync(`${ctx.ledgerPath}.unreadable`),
  );
});

test('refresh.mjs --check against the fixture with a bumped TOC version prints due=sources', () => {
  const fixtures = join(root, 'tests', 'fixtures');
  const out = execFileSync(
    process.execPath,
    [
      join(root, 'tools', 'refresh.mjs'),
      '--check',
      '--addons',
      join(fixtures, 'addons'),
      '--ledger',
      join(fixtures, 'refresh', 'bumped.json'),
      '--specs',
      join(fixtures, 'refresh', 'specs.json'),
    ],
    { encoding: 'utf8' },
  );
  assert.match(out, /^due=sources stale=\d+$/m);
  assert.match(out, /^source=GatherLite recorded=8\.4\.12 installed=8\.4\.13$/m);
});
