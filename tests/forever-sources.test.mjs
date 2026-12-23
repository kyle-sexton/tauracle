import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  appendFileSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  utimesSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { EXTRACTORS } from '../tools/forever/extract.mjs';
import { writeSource } from '../tools/forever/extract/lib.mjs';
import { runAccuracy } from '../tools/forever/accuracy.mjs';
import {
  NO_FACTS,
  SOURCES,
  addonChanges,
  formatTable,
  installedAddons,
  newestReleases,
  runSources,
  sourceReport,
} from '../tools/forever/sources.mjs';

const sandbox = (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-sources-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const T0 = new Date('2026-12-12T10:00:00Z');
const T1 = new Date('2026-12-13T10:00:00Z');
const quest = (id, level) => ({ id, fields: { name: `Quest ${id}`, level } });
let tick = 0;
/** Writes a source's quests; each write gets its own file time, as a day's run would. */
function put(root, source, quests, build) {
  writeSource(root, source, { quest: quests }, { build });
  tick += 1;
  const at = new Date(T0.getTime() + tick * 1000);
  utimesSync(join(root, 'out', source, 'quest.jsonl'), at, at);
}
const lineOf = (lines, source) => lines.find((l) => l.startsWith(`  ${source} `));

test("every extractor's source is in the table", () => {
  for (const name of Object.keys(EXTRACTORS)) assert.ok(SOURCES[name], name);
});

for (const source of Object.keys(SOURCES)) {
  test(`${source}: a quest added, one removed and one changed are reported with the new version, once`, async (t) => {
    const root = sandbox(t);
    put(root, source, [quest(1, 5), quest(2, 6), quest(3, 7)], '1.0');
    assert.equal(
      lineOf(await runSources({ root, now: () => T0 }), source),
      `  ${source} 1.0: first read`,
    );
    assert.equal(
      lineOf(await runSources({ root, now: () => T0 }), source),
      `  ${source} 1.0: no change`,
    );
    put(root, source, [quest(1, 5), quest(2, 9), quest(4, 8)], '1.1');
    assert.equal(
      lineOf(await runSources({ root, now: () => T1 }), source),
      `  ${source} 1.1: 1.0 -> 1.1: quest +1 -1 ~1 (4,2,3)`,
    );
    assert.ok(
      sourceReport(root).some((l) => l.includes(`${source} 1.1: 1.0 -> 1.1`)),
      'the report tells it too',
    );
    assert.equal(
      lineOf(await runSources({ root, now: () => T1 }), source),
      `  ${source} 1.1: no change`,
    );
  });
}

test('a new version with the same data says so; a source that goes is named', async (t) => {
  const root = sandbox(t);
  put(root, 'questie', [quest(1, 5)], '1.0');
  await runSources({ root });
  put(root, 'questie', [quest(1, 5)], '1.1');
  assert.equal(
    lineOf(await runSources({ root }), 'questie'),
    '  questie 1.1: version 1.0 -> 1.1, same data',
  );
  rmSync(join(root, 'out', 'questie'), { recursive: true });
  assert.ok((await runSources({ root })).includes('  questie: gone'));
});

function addon(dir, folder, version, extra = '') {
  mkdirSync(join(dir, folder), { recursive: true });
  writeFileSync(
    join(dir, folder, `${folder}.toc`),
    `## Interface: 16001\n## Version: ${version}\n${extra}`,
  );
}

test("an addon's version comes from its Forever TOC when it ships one", (t) => {
  const dir = sandbox(t);
  addon(dir, 'Questie', '1', '## X-Curse-Project-ID: 334372\n');
  writeFileSync(
    join(dir, 'Questie', 'Questie_Forever.toc'),
    '## Version: 12.18.0 \n## X-Curse-Project-ID: 334372\n',
  );
  mkdirSync(join(dir, 'NoToc'));
  assert.deepEqual(installedAddons(dir), { Questie: { version: '12.18.0', curse: 334372 } });
});

test('an addon that came, went, changed version, or that nothing here explains is named', () => {
  const was = { Pawn: { version: '1' }, Details: { version: '1' } };
  const now = { Pawn: { version: '2' }, QuestHelperX: { version: '1' } };
  assert.deepEqual(addonChanges(was, now), {
    added: ['QuestHelperX'],
    removed: ['Details'],
    updated: ['Pawn 1 -> 2'],
    unread: ['QuestHelperX'],
  });
  assert.deepEqual(
    addonChanges(undefined, now).added,
    [],
    'the first run has nothing to compare with',
  );
});

test('an addon read for facts is never also listed as holding none', () => {
  for (const { addon: folder } of Object.values(SOURCES))
    assert.ok(!folder || !NO_FACTS.some(([re]) => re.test(folder)), folder);
});

const release = (displayName, date, gameVersions = ['1.60.1'], releaseType = 1) => ({
  displayName,
  fileName: `${displayName}.zip`,
  dateCreated: `${date}T00:00:00Z`,
  gameVersions,
  releaseType,
});

test('the newest release for this client is compared with the installed one; one request per project; nothing is installed', async () => {
  const asked = [];
  const lists = {
    1: [
      release('v2.1', '2026-12-10', ['12.0.0']),
      release('v2.0-beta', '2026-12-09', ['1.60.1'], 2),
      release('v1.9', '2026-12-08'),
      release('v1.8', '2026-12-01'),
    ],
    2: [release('3.0', '2026-12-01')],
    3: [release('9.9', '2026-12-01')],
  };
  const plain = async (url) => {
    const id = /mods\/(\d+)\//.exec(url)[1];
    asked.push(id);
    return lists[id]
      ? { status: 200, text: JSON.stringify({ data: lists[id] }) }
      : { status: 403, text: '' };
  };
  const releases = await newestReleases({
    plain,
    addons: {
      A: { version: 'v1.8', curse: 1 },
      APart: { version: 'v1.8', curse: 1 },
      B: { version: '3.0', curse: 2 },
      C: { version: '4', curse: 3 },
      D: { version: '1', curse: 4 },
      E: { version: '1' },
    },
  });
  assert.deepEqual(asked, ['1', '2', '3', '4']);
  assert.deepEqual(releases.A, {
    installed: 'v1.8',
    newest: 'v1.9',
    date: '2026-12-08',
    newer: true,
  });
  assert.equal(releases.B.newer, false);
  assert.equal(releases.C.newer, null, 'no listed release carries the installed version');
  assert.deepEqual(releases.D, { installed: '1', error: 'HTTP 403' });
});

test('an installed version is not taken for a longer release number that contains it', async () => {
  const data = [
    release('Pawn-11.1.1', '2026-12-12'),
    release('Pawn-1.10', '2026-12-10'),
    release('Pawn-1.1b', '2026-12-09'),
    release('Pawn-v1.1', '2026-12-08'),
  ];
  const plain = async () => ({ status: 200, text: JSON.stringify({ data }) });
  const newer = async (version) =>
    (await newestReleases({ plain, addons: { Pawn: { version, curse: 1 } } })).Pawn.newer;
  assert.equal(await newer('1.1'), true);
  assert.equal(await newer('11.1.1'), false);
  assert.equal(await newer('1.2'), null);
});

test('the run reports a newer release, an installed version the list does not carry, and an unread list', async (t) => {
  const root = sandbox(t);
  const addonsDir = join(root, 'AddOns');
  addon(addonsDir, 'Pawn', '1.0', '## X-Curse-Project-ID: 1\n');
  addon(addonsDir, 'Auctionator', '7', '## X-Curse-Project-ID: 2\n');
  addon(addonsDir, 'GatherLite', '1', '## X-Curse-Project-ID: 3\n');
  const data = {
    1: [release('1.1', '2026-12-08'), release('1.0', '2026-12-01')],
    2: [release('358', '2026-12-08')],
  };
  const plain = async (url) => {
    const id = /mods\/(\d+)\//.exec(url)[1];
    return data[id]
      ? { status: 200, text: JSON.stringify({ data: data[id] }) }
      : { status: 500, text: '' };
  };
  const lines = await runSources({ root, addonsDir, plain });
  assert.ok(
    lines.includes('  addon Pawn: 1.0 installed, 1.1 released 2026-12-08'),
    lines.join('\n'),
  );
  assert.ok(
    lines.includes(
      '  addon Auctionator: 7 installed, not among the listed releases; newest 358 of 2026-12-08',
    ),
    lines.join('\n'),
  );
  assert.ok(lines.includes('  addon GatherLite: newest release not read (HTTP 500)'));
  assert.match(readFileSync(join(addonsDir, 'Pawn', 'Pawn.toc'), 'utf8'), /Version: 1\.0/);
});

test("the report's table gives each source's version, records and how often the evidence backs it", async (t) => {
  const root = sandbox(t);
  put(root, 'client-cache', [quest(1, 5), quest(2, 6)], '71309');
  put(root, 'questie', [quest(1, 5), quest(2, 7)], '1.1');
  await runAccuracy({ root, now: () => T0 });
  await runSources({ root });
  const row = sourceReport(root).find((l) => l.startsWith('  questie '));
  assert.match(row, /^ {2}questie +quests, NPC and object places, drops +1\.1 +2 +75\.0% of 4$/);
});

test('nothing measured yet: the report says how to', () => {
  assert.deepEqual(formatTable({ state: null, accuracy: null }), [
    'sources: none measured yet (node tools/forever/sources.mjs)',
  ]);
});

test("a damaged line in one source is named, and the others' changes are told", async (t) => {
  const root = sandbox(t);
  for (const source of ['questie', 'rxp']) put(root, source, [quest(1, 5)], '1.0');
  await runSources({ root });
  for (const source of ['questie', 'rxp']) put(root, source, [quest(1, 6)], '1.1');
  appendFileSync(join(root, 'out', 'questie', 'quest.jsonl'), '{"id":2,"fi\n');
  const lines = await runSources({ root });
  assert.equal(lineOf(lines, 'questie'), '  questie 1.1: could not be read (quest.jsonl line 2)');
  assert.equal(lineOf(lines, 'rxp'), '  rxp 1.1: 1.0 -> 1.1: quest +0 -0 ~1 (1)');
  put(root, 'questie', [quest(1, 6)], '1.1');
  assert.equal(
    lineOf(await runSources({ root }), 'questie'),
    '  questie 1.1: quest +0 -0 ~1 (1)',
    'the change waits for a whole file',
  );
});

test('a source whose manifest or reading failed says so at its old version, and the rest are told', async (t) => {
  const root = sandbox(t);
  for (const source of ['questie', 'rxp', 'pawn']) put(root, source, [quest(1, 5)], '1.0');
  await runSources({ root });
  writeFileSync(join(root, 'out', 'questie', 'manifest.json'), '{');
  put(root, 'pawn', [quest(1, 6)], '1.0');
  const lines = await runSources({
    root,
    failed: { rxp: 'no taxi nodes', spoken: 'holds no table' },
  });
  assert.match(lineOf(lines, 'questie'), /^ {2}questie 1\.0: could not be read \(.+\)$/);
  assert.equal(lineOf(lines, 'rxp'), '  rxp 1.0: could not be read (no taxi nodes)');
  assert.equal(
    lines.find((l) => l.startsWith('  spoken')),
    '  spoken -: could not be read (holds no table)',
  );
  assert.equal(lineOf(lines, 'pawn'), '  pawn 1.0: quest +0 -0 ~1 (1)');
  assert.ok(sourceReport(root).includes('  rxp 1.0: could not be read (no taxi nodes)'));
});

test('the first look at the addons compares with nothing', () => {
  assert.deepEqual(addonChanges(undefined, { Pawn: { version: '2' } }), {
    added: [],
    removed: [],
    updated: [],
    unread: [],
  });
});
