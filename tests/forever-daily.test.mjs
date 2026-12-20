// tools/forever/daily.mjs: the daily pipeline over an injected Wowhead, wago.tools and Firecrawl (20 NPCs, 10 listed as
// new): day 1 reads everything once; day 2, with the same build and list, makes no tooltip request and spends only the
// list page's credit; a build change re-checks every tooltip conditionally (304) and runs the build-gated steps; a list
// row that changes costs one tooltip request, plus one page credit when its envChange changed. Expected counts are
// worked by hand from the fake: 20 tooltips, 1 list page (20 rows, under the 1,000 cap), 10 page candidates.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { STEP_TABLE, dailySteps, meter, runDaily } from '../tools/forever/daily.mjs';

const NPC_PAGE = readFileSync(
  join(import.meta.dirname, 'fixtures', 'forever', 'wowhead-page', 'npc-157.html'),
  'utf8',
).replace(/^--[^\n]*\n/, '');
const DAY = 86400000;
const IDS = Array.from({ length: 20 }, (_, i) => i + 1);
const tooltip = (id) =>
  JSON.stringify({
    name: `Npc ${id}`,
    tooltip: `<table><tr><td><b class="q">Npc ${id}</b></td></tr><tr><td>Level 5 Beast (Normal)</td></tr></table>`,
  });

function world(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-daily-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const wowRoot = join(dir, 'game', '_forever_');
  mkdirSync(wowRoot, { recursive: true });
  let time = Date.parse('2026-12-04T05:00:00Z');
  const site = {
    version: '1.60.1.71091',
    key: 'aaaa',
    open: { level: 5 },
    rows: Object.fromEntries(
      IDS.map((id) => [id, { name: `NPC ${id}`, status: id > 10 ? 'new' : 'unchanged' }]),
    ),
  };
  const setBuild = () => {
    writeFileSync(
      join(dir, 'game', '.build.info'),
      `Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|Version!STRING:0|Product!STRING:0\nus|1|${site.key}|${site.version}|wowf\n`,
    );
  };
  setBuild();
  const listHtml = () => {
    const data = IDS.map((id) => ({
      id,
      name: site.rows[id].name,
      minlevel: 1,
      maxlevel: 2,
      envChange: { status: site.rows[id].status, labels: [], lines: [] },
    }));
    return `<script>Filter.init(${JSON.stringify({ page: 'npcs', activeFilters: [] })});</script>\n<script>new Listview(${JSON.stringify({ id: 'npcs', template: 'npc', data }).slice(0, -1)},"extraCols":[Listview.extraCols.popularity]});</script>`;
  };
  const plain = async (url, init = {}) => {
    const u = new URL(url);
    if (u.hostname === 'raw.githubusercontent.com') {
      const { level } = site.open;
      if (site.open.down && !u.pathname.endsWith('/index.json')) return { status: 500, text: '' };
      if (u.pathname.endsWith('/index.json'))
        return {
          status: 200,
          text: JSON.stringify({
            products: {
              wowf: {
                [site.version]: {
                  'quests.enUS': { records: 1, sources: level, lastCollectedOn: '2026-12-04' },
                },
              },
            },
          }),
        };
      return {
        status: 200,
        text: JSON.stringify({ quests: { 1: { title: 'Open', level, minLevel: 1 } } }),
      };
    }
    if (u.hostname === 'www.curseforge.com')
      return {
        status: 200,
        text: JSON.stringify({
          data: ['12.0.0', '11.4.11'].map((v) => ({
            displayName: v,
            fileName: `${v}.zip`,
            releaseType: 1,
            gameVersions: ['1.60.1'],
            dateCreated: '2026-12-10T00:00:00Z',
          })),
        }),
      };
    if (u.hostname === 'wago.tools')
      return {
        status: 200,
        text: JSON.stringify({
          wowf: [{ version: site.version, build_config: site.key, created_at: '2026-12-01' }],
        }),
      };
    if (u.hostname === 'nether.wowhead.com') {
      const text = tooltip(Number(u.pathname.split('/').pop()));
      const etag = `W/"${createHash('sha256').update(text).digest('hex').slice(0, 8)}:${site.version}"`;
      return init.headers?.['If-None-Match'] === etag
        ? { status: 304, text: '', etag }
        : { status: 200, text, etag };
    }
    return { status: 403, text: 'Forbidden' };
  };
  const firecrawl = async (url) => (url.endsWith('/npcs') ? listHtml() : NPC_PAGE);
  const live = {
    cacheRoot: join(dir, 'web-cache'),
    rawCacheRoot: join(dir, 'web-cache', '.raw'),
    ledgerPath: join(dir, 'refresh.json'),
    now: () => new Date(time),
    limits: { dailyCap: null, researchBudget: null, floor: 0, failureRetryDays: 7, hosts: {} },
    plain,
    firecrawl,
    remainingCredits: async () => 1e6,
  };
  const { web, counts } = meter(live);
  const root = join(dir, 'forever');
  const ran = [];
  const stub = (name) => async () => {
    ran.push(name);
    return { code: 0 };
  };
  const lines = [];
  const day = async () => {
    lines.length = 0;
    ran.length = 0;
    const steps = {
      ...dailySteps({
        config: { wowRoot },
        web,
        root,
        overridesDir: join(dir, 'overrides'),
        observedPath: join(dir, 'none.json'),
        questsDir: join(dir, 'no-quests'),
        types: { lists: ['npc'], tooltips: ['npc'], pages: ['npc'] },
        log: (l) => lines.push(l),
      }),
      db2: stub('db2'),
      'spell-supersede': stub('spell-supersede'),
      foreverdb: stub('foreverdb'),
      consensus: stub('consensus'),
      'consensus-all': stub('consensus-all'),
    };
    const r = await runDaily({
      steps,
      counts,
      statePath: join(root, 'state', 'daily.json'),
      now: () => new Date(time),
      clock: () => time,
      log: (l) => lines.push(l),
    });
    const s = r.steps;
    return {
      code: r.code,
      tooltips: s.tooltips.requests['nether.wowhead.com'] ?? 0,
      credits: Object.values(s).reduce((a, x) => a + x.credits, 0),
      listCredits: s.lists.credits,
      pageCredits: s.pages.credits,
      ran: [...ran],
      lines: [...lines],
    };
  };
  return {
    site,
    setBuild,
    day,
    addonsDir: join(wowRoot, 'Interface', 'AddOns'),
    next: (d = 1) => {
      time += d * DAY;
    },
  };
}

test('day 1 reads everything; day 2 makes no tooltip request and spends one list credit; a build change re-checks every tooltip', async (t) => {
  const w = world(t);
  const d1 = await w.day();
  assert.equal(d1.code, 0, d1.lines.join('\n'));
  assert.deepEqual(
    { tooltips: d1.tooltips, listCredits: d1.listCredits, pageCredits: d1.pageCredits },
    { tooltips: 20, listCredits: 1, pageCredits: 20 },
  );
  assert.ok(!d1.lines.some((l) => l.includes('## Interface')), 'the addon TOC names this client');
  assert.deepEqual(
    d1.ran,
    ['db2', 'spell-supersede', 'foreverdb', 'consensus-all'],
    'first day: the build-gated and weekly steps run; consensus-all covers consensus',
  );
  assert.ok(
    d1.lines.some((l) =>
      /^step tooltips gate=daily cost=free exit=0 requests=20 \(nether\.wowhead\.com:20\) credits=0 skipped=0 ms=\d+/.test(
        l,
      ),
    ),
    d1.lines.join('\n'),
  );
  assert.ok(
    d1.lines.includes(
      '  npc tooltip: listed=20 never-fetched=0 failed transient=0 (next run) permanent=0 last-full=2026-12-04T05:00:00.000Z build=1.60.1.71091:aaaa',
    ),
    d1.lines.join('\n'),
  );

  w.next();
  const d2 = await w.day();
  assert.deepEqual({ tooltips: d2.tooltips, credits: d2.credits }, { tooltips: 0, credits: 1 });
  assert.deepEqual(d2.ran, ['foreverdb', 'consensus']);
  assert.ok(
    d2.lines.some((l) => /^step tooltips .* requests=0 credits=0 skipped=20 /.test(l)),
    d2.lines.join('\n'),
  );
  assert.ok(
    d2.lines.some((l) =>
      /^step db2 gate=build cost=free skipped reason="build 1\.60\.1\.71091:aaaa unchanged"$/.test(
        l,
      ),
    ),
  );

  w.next();
  w.site.version = '1.60.2.71200';
  w.site.key = 'bbbb';
  w.setBuild();
  const d3 = await w.day();
  assert.deepEqual(
    { tooltips: d3.tooltips, credits: d3.credits },
    { tooltips: 20, credits: 1 },
    'conditional re-check of every tooltip; no page is bought again',
  );
  assert.ok(
    d3.lines.some((l) =>
      /^step build .* client interface=16002 differs from "## Interface: 16001" in addon\/Tauracle\/Tauracle\.toc$/.test(
        l,
      ),
    ),
    d3.lines.join('\n'),
  );
  assert.deepEqual(d3.ran, ['db2', 'spell-supersede', 'foreverdb', 'consensus']);

  w.next();
  w.site.rows[5].name = 'NPC five';
  w.site.rows[12].status = 'updated';
  const d4 = await w.day();
  assert.deepEqual(
    { tooltips: d4.tooltips, listCredits: d4.listCredits, pageCredits: d4.pageCredits },
    { tooltips: 2, listCredits: 1, pageCredits: 1 },
  );
});

test("an updated addon, a changed open data file and a newer release are in the next morning's report by name", async (t) => {
  const w = world(t);
  const spoken = join(w.addonsDir, 'Spoken_Quests');
  const install = (version, ender) => {
    mkdirSync(join(spoken, 'Data'), { recursive: true });
    writeFileSync(
      join(spoken, 'Spoken_Quests.toc'),
      `## Version: ${version}\n## X-Curse-Project-ID: 1\n`,
    );
    writeFileSync(
      join(spoken, 'Data', 'Compendium.lua'),
      `SpokenQuestsCompendium = { quests = { [26] = { "Lessons Anew", ender = ${ender} } } }`,
    );
  };
  install('11.4.11', 12042);
  const first = await w.day();
  assert.equal(first.code, 0, first.lines.join('\n'));
  assert.ok(first.lines.includes('  spoken 11.4.11: first read'), first.lines.join('\n'));
  assert.ok(
    first.lines.includes('  addon Spoken_Quests: 11.4.11 installed, 12.0.0 released 2026-12-10'),
  );

  w.next();
  install('12.0.0', 7);
  w.site.open.level = 6;
  w.site.rows[5].name = 'NPC five';
  const { lines } = await w.day();
  const report = lines.slice(lines.findIndex((l) => l.startsWith('step sources ')));
  for (const line of [
    '  spoken 12.0.0: 11.4.11 -> 12.0.0: quest +0 -0 ~1 (26)',
    '  eglink 1.60.1.71091: quest +0 -0 ~1 (1)',
    '  wowhead-list 2026-12-05: npc +0 -0 ~1 (5)',
    '  addon Spoken_Quests 11.4.11 -> 12.0.0',
  ]) {
    assert.ok(report.includes(line), `${line}\n${report.join('\n')}`);
  }

  w.next();
  const quiet = await w.day();
  assert.ok(
    quiet.lines.includes('  spoken 12.0.0: no change') &&
      quiet.lines.includes('  eglink 1.60.1.71091: no change'),
    quiet.lines.join('\n'),
  );
});

test('consensus-all runs again once its last run is a week old', async (t) => {
  const w = world(t);
  await w.day();
  const ran = [];
  for (let i = 1; i <= 7; i += 1) {
    w.next();
    ran.push((await w.day()).ran.includes('consensus-all'));
  }
  assert.deepEqual(ran, [false, false, false, false, false, false, true]);
});

test('every step names its gate and cost class', () => {
  for (const s of STEP_TABLE) {
    assert.ok(['build', 'daily', 'weekly'].includes(s.gate), s.name);
    assert.ok(['free', 'credits', 'quota', 'local'].includes(s.costClass), s.name);
  }
});

test('an addon and an open data file that cannot be read fail their steps and say so; the rest of the day is told', async (t) => {
  const w = world(t);
  const data = join(w.addonsDir, 'Spoken_Quests', 'Data');
  mkdirSync(data, { recursive: true });
  writeFileSync(
    join(data, 'Compendium.lua'),
    'SpokenQuestsCompendium = { quests = { [26] = { "Lessons Anew", ender = 7 } } }',
  );
  assert.equal((await w.day()).code, 0);

  w.next();
  writeFileSync(join(data, 'Compendium.lua'), 'SpokenQuestsCompendium = {}');
  Object.assign(w.site.open, { down: true, level: 6 });
  w.site.rows[5].name = 'NPC five';
  const { code, lines } = await w.day();
  assert.equal(code, 1);
  for (const step of ['extract', 'eglink'])
    assert.ok(
      lines.some((l) => l.startsWith(`step ${step} `) && l.includes(' exit=1 ')),
      step,
    );
  for (const source of ['spoken', 'eglink'])
    assert.ok(
      lines.some((l) => new RegExp(`^ {2}${source} \\S+: could not be read \\(.+\\)`).test(l)),
      `${source}\n${lines.join('\n')}`,
    );
  assert.ok(lines.includes('  wowhead-list 2026-12-05: npc +0 -0 ~1 (5)'), lines.join('\n'));
});
