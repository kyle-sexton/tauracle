import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  arrivalQuests,
  compileGuideText,
  compileRoutes,
  factionSummary,
  guidesFor,
  placeSticky,
  sideQuests,
  renderRouteLua,
  splitCautions,
  writeFactionData,
  zoneIds,
} from '../tools/route.mjs';
import { readGlobals } from '../tools/lua.mjs';

const rxp = join(import.meta.dirname, 'fixtures', 'addons', 'RXPGuides');

test('only the route files GuideList-forever.xml lists are parsed; dungeon and non-route files are skipped', () => {
  const { report } = compileRoutes(rxp);
  assert.deepEqual(
    { listed: report.listed, skipped: report.skipped, parsed: report.parsed },
    { listed: 5, skipped: 3, parsed: 2 },
  );
  assert.equal(report.version, '4.11.35');
  assert.match(report.hash, /^[0-9a-f]{16}$/);
});

test('a guide keeps its name, next guide, faction, default races and variant', () => {
  const { guides } = compileRoutes(rxp);
  const standard = guides.find((g) => g.name === '1-6 Mulgore');
  assert.deepEqual(
    {
      next: standard.next,
      faction: standard.faction,
      defaultfor: standard.defaultfor,
      variant: standard.variant,
    },
    { next: '6-12 Mulgore', faction: 'Horde', defaultfor: 'Tauren', variant: 'standard' },
  );
  assert.equal(guides.find((g) => g.name === '1-13 Mulgore').variant, 'survival');
});

test('each line becomes an element with its own filter, and a step keeps its guards and tags', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  assert.equal(steps[0].filter, '!Tauren');
  assert.equal(steps[0].completewith, 'next');
  const talk = steps[1];
  assert.deepEqual(
    talk.elements.filter((e) => e.kind === 'accept').map((e) => [e.questId, e.filter ?? null]),
    [
      [747, null],
      [752, 'Druid'],
      [9999, 'Orc'],
    ],
  );
  assert.deepEqual(talk.point, {
    uiMapId: 1412,
    instance: 1,
    x: -259.85,
    y: -2914.28,
    zone: 'Mulgore',
    zx: 0.4451,
    zy: 0.7754,
    space: 'world',
  });
  assert.equal(talk.text, 'Speak with Grull Hawkwind');
  assert.deepEqual(steps[2].guards, [{ kind: 'isOnQuest', questId: 747 }]);
  assert.equal(steps[2].optional, true);
  assert.deepEqual(steps[2].elements, [
    { kind: 'xp', level: 3, xp: 1150, text: 'Level up to 1150 of 1400 xp' },
  ]);
});

test('.xp <N,1 and .xp >N,1 are level guards on the step; .xp N-M is a checkpoint M xp short of level N', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  const turnin = steps[steps.length - 1];
  assert.deepEqual(turnin.guards, [
    { kind: 'minlevel', level: 5 },
    { kind: 'belowlevel', level: 20, xp: 500 },
  ]);
  assert.deepEqual(
    turnin.elements.filter((e) => e.kind === 'xp'),
    [
      { kind: 'xp', level: 5, text: 'Reach level 5' },
      { kind: 'xp', level: 6, xp: -400, text: 'Stop 400 xp short of level 6' },
    ],
  );
  assert.equal(compileRoutes(rxp).report.ignored.xp, undefined);
});

test('a `--` comment is dropped from every line as RXPGuides drops it: filters, tags and text keep only the code before it; text shows a name without its NPC id', () => {
  const { guide } = compileGuideText(
    [
      '#name 1-6 Test --the start',
      '#next 6-10 Next << Hunter --hunters go on',
      '#next 6-11 Other;6-12 Third << !Hunter',
      'step << skip --Warrior/Rogue',
      '    .accept 1 --comment << Rogue',
      '    .accept 2 << Rogue --Mage',
      '>>Kill |cRXP_ENEMY_Boars::2966|r --not wolves',
      '>>|cRXP_WARN_Save 2 silver|r << Priest',
      '    .xp 7',
      '    .xp 18.75',
      '    .xp 9-40',
      '#completewith next --until the turn-in',
      '    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12',
    ].join('\n'),
    { zones: new Map([['Mulgore', 1412]]) },
  );
  assert.equal(guide.name, '1-6 Test');
  assert.equal(guide.next, '6-10 Next << Hunter;6-11 Other << !Hunter;6-12 Third << !Hunter');
  const [step] = guide.steps;
  assert.equal(step.filter, 'skip');
  assert.deepEqual(
    step.elements.filter((e) => e.questId).map((e) => [e.questId, e.filter ?? null]),
    [
      [1, null],
      [2, 'Rogue'],
    ],
  );
  assert.deepEqual(
    step.elements.filter((e) => e.kind === 'xp'),
    [
      { kind: 'xp', level: 7, text: 'Grind to level 7' },
      { kind: 'xp', level: 18, xp: 0.75, text: 'Grind until you are 75% into level 18' },
      { kind: 'xp', level: 9, xp: -40, text: 'Grind until you are 40 xp away from level 9' },
    ],
  );
  assert.equal(step.text, 'Kill Boars');
  assert.deepEqual(step.warnings, [{ text: 'Save 2 silver', filter: 'Priest' }]);
  assert.equal(step.completewith, 'next');
  assert.deepEqual([step.point.zx, step.point.zy], [0.4451, 0.7754]);
});

test('warnings keep their text without colour codes; acting directives become text only', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  const kill = steps[3];
  assert.deepEqual(kill.warnings, ['Old striders bite harder']);
  assert.deepEqual(
    kill.elements.map((e) => e.kind),
    ['complete', 'text'],
  );
  assert.equal(kill.elements[1].text, 'Learn spell 5185');
  const survival = compileRoutes(rxp).guides.find((g) => g.name === '1-13 Mulgore');
  assert.deepEqual(survival.steps[1].warnings, ['Watch for Bristleback Quilboars in groups']);
});

const CAUTION_CASES = [
  {
    name: 'caution sentence last (the Stonetalon harpies step)',
    lines: [
      ">>Kill |cRXP_ENEMY_Harpies|r. Be careful as the Slayers execute you when you're below 20% health",
    ],
    text: 'Kill Harpies.',
    warnings: ["Be careful as the Slayers execute you when you're below 20% health"],
  },
  {
    name: 'caution sentence first',
    lines: ['>>Careful, the boars charge. Kill Boars.'],
    text: 'Kill Boars.',
    warnings: ['Careful, the boars charge.'],
  },
  {
    name: 'caution sentence in the middle',
    lines: ['>>Kill Wolves. Beware of the patrol! Loot their pelts.'],
    text: 'Kill Wolves. Loot their pelts.',
    warnings: ['Beware of the patrol!'],
  },
  {
    name: 'caution sentence only: the text keeps it',
    lines: ['>>Watch out for the elite ogre'],
    text: 'Watch out for the elite ogre',
    warnings: ['Watch out for the elite ogre'],
  },
  {
    name: 'each prefix, any case',
    lines: [
      '>>Go in. BE CAREFUL here. careful there. beware the pit. WATCH OUT above. avoid the camp.',
    ],
    text: 'Go in.',
    warnings: [
      'BE CAREFUL here.',
      'careful there.',
      'beware the pit.',
      'WATCH OUT above.',
      'avoid the camp.',
    ],
  },
  {
    name: 'a word starting with a prefix is no caution',
    lines: ['>>Kill Avoidance Bots. Carefully loot them.'],
    text: 'Kill Avoidance Bots. Carefully loot them.',
    warnings: [],
  },
  {
    name: 'a filtered line gives its caution with the filter and no text',
    lines: ['>>Kill Boars', '>>Use Rend. Avoid the yeti cave << Warrior'],
    text: 'Kill Boars',
    warnings: [{ text: 'Avoid the yeti cave', filter: 'Warrior' }],
  },
  {
    name: 'no caution sentence',
    lines: ['>>Kill Boars. Loot them.'],
    text: 'Kill Boars. Loot them.',
    warnings: [],
  },
  {
    name: 'a cRXP_WARN_ line stays one warning',
    lines: ['>>Kill Boars', '>>|cRXP_WARN_Be careful. Avoid them|r'],
    text: 'Kill Boars',
    warnings: ['Be careful. Avoid them'],
  },
];

for (const c of CAUTION_CASES) {
  test(`a caution sentence in a step's text becomes a Careful warning: ${c.name}`, () => {
    const { guide } = compileGuideText(
      ['#name Cautions', 'step', ...c.lines.map((l) => `    ${l}`)].join('\n'),
    );
    const [step] = guide.steps;
    assert.deepEqual(
      { text: step.text, warnings: step.warnings },
      { text: c.text, warnings: c.warnings },
    );
  });
}

test('splitCautions keeps the line whole when every sentence is a caution, and splits only after . ! or ?', () => {
  assert.deepEqual(splitCautions('Beware. Avoid it.'), {
    text: 'Beware. Avoid it.',
    cautions: ['Beware.', 'Avoid it.'],
  });
  assert.deepEqual(splitCautions('Kill 5.5 boars, avoid wolves'), {
    text: 'Kill 5.5 boars, avoid wolves',
    cautions: [],
  });
});

test('steps for other seasons are dropped, unknown directives are counted, and every directive is accounted for', () => {
  const { guides, report } = compileRoutes(rxp);
  const ids = guides
    .flatMap((g) => g.steps.flatMap((s) => s.elements.map((e) => e.questId)))
    .filter(Boolean);
  assert.ok(!ids.includes(8888), 'Season of Discovery step dropped');
  assert.deepEqual(report.unknown, { frobnicate: 1 });
  assert.ok(report.ignored.mob >= 1);
  assert.equal(report.ignored.target, undefined, '.target is compiled, not ignored');
  assert.deepEqual(guides.find((g) => g.name === '1-6 Mulgore').steps[1].elements.at(-1), {
    kind: 'target',
    name: 'Grull Hawkwind',
  });
  assert.equal(report.world, 3);
});

test('flight, hearth, bind, gossip, item, target and reward directives compile into step elements and guards', () => {
  const text = [
    '#name Directives',
    'step',
    '    .fly Crossroads >>Fly to The Crossroads',
    '    .fly Westfall >> Fly to Westfall << !NightElf',
    '    .target +Dark Cleric Duesten << Priest',
    '    .target Falfaan Halfwind::271465',
    'step',
    '    .home >>Set your Hearthstone to Crossroads',
    '    .bindlocation 380',
    'step',
    '    .hs >> Hearth to Thunder Bluff',
    '    .bindlocation 1638,1',
    '    .use 6948',
    '    .use 2862 << Rogue/Warrior --Rough Sharpening Stone (1)',
    'step',
    '    .gossipoption 95406 >> Talk to |cRXP_FRIENDLY_The Threshwackonator 4100|r to start the escort',
    '    .skipgossipid 137550 --I would like to buy from you.',
    '    .skipgossip',
    '    .skipgossip 3544,1,2',
    'step',
    '    .turnin 457,2 >> Turn in The Balance of Nature',
    '    .turnin 458 >> Turn in another',
    '    .complete 747,1',
  ].join('\n');
  const { guide, report } = compileGuideText(text);
  const [fly, home, hs, gossip, turnin] = guide.steps;
  assert.deepEqual(fly.elements, [
    { kind: 'fly', location: 'Crossroads', text: 'Fly to The Crossroads' },
    { kind: 'fly', location: 'Westfall', text: 'Fly to Westfall', filter: '!NightElf' },
    { kind: 'target', name: 'Dark Cleric Duesten', filter: 'Priest' },
    { kind: 'target', name: 'Falfaan Halfwind' },
  ]);
  assert.deepEqual(home.elements, [{ kind: 'home', text: 'Set your Hearthstone to Crossroads' }]);
  assert.deepEqual(home.guards, [{ kind: 'bindlocation', areaId: 380 }]);
  assert.deepEqual(hs.elements, [
    { kind: 'hs', text: 'Hearth to Thunder Bluff' },
    { kind: 'use', itemId: 6948 },
    { kind: 'use', itemId: 2862, filter: 'Rogue/Warrior' },
  ]);
  assert.deepEqual(hs.guards, [{ kind: 'bindlocation', areaId: 1638, reverse: true }]);
  assert.deepEqual(gossip.elements, [
    {
      kind: 'gossip',
      options: [95406],
      text: 'Talk to The Threshwackonator 4100 to start the escort',
    },
    { kind: 'gossip', options: [137550] },
    { kind: 'skipgossip' },
    { kind: 'skipgossip', choices: [3544, 1, 2] },
  ]);
  assert.deepEqual(turnin.elements, [
    { kind: 'turnin', questId: 457, reward: 2, text: 'Turn in The Balance of Nature' },
    { kind: 'turnin', questId: 458, text: 'Turn in another' },
    { kind: 'complete', questId: 747, objective: 1 },
  ]);
  assert.deepEqual(
    { unknown: report.unknown, ignored: report.ignored },
    { unknown: {}, ignored: {} },
  );
});

test('a step keeps every waypoint, its drawn lines and pins, its flight path to get, and the death-skip hint', () => {
  const zones = new Map([
    ['Loch Modan', 1432],
    ['Darnassus', 1457],
  ]);
  const text = [
    '#name 1-2 Test',
    'step',
    '    .goto Loch Modan,33.9,50.9',
    '    .goto 1432/0,-3006.61,-5259.57,15,0',
    '    .line Loch Modan,36.72,41.97,37.24,43.19',
    '    .line 1438/1,971.91,9852.35,1257.55,10004.39',
    '    .line Nowhere,1,2,3,4',
    '    .pin 1457,50.27,76.45,Tornado',
    'step',
    '    .goto Darnassus,60.6,66.4',
    '    .fp Thelsamar >> Get the Thelsamar flight path',
    '    .fp Menethil Harbor,1 >> Fly there if you have it',
    '    .deathskip >> Die and respawn at the Spirit Healer << Hunter',
  ].join('\n');
  const { guide, report } = compileGuideText(text, { zones });
  const [walk, fp] = guide.steps;
  assert.deepEqual(walk.point, {
    zone: 'Loch Modan',
    zx: 0.339,
    zy: 0.509,
    uiMapId: 1432,
    space: 'map',
  });
  assert.deepEqual(
    walk.points,
    [{ uiMapId: 1432, instance: 0, x: -3006.61, y: -5259.57, space: 'world' }],
    'the waypoints after the first',
  );
  assert.deepEqual(walk.lines, [
    {
      uiMapId: 1432,
      points: [
        [0.3672, 0.4197],
        [0.3724, 0.4319],
      ],
    },
    {
      uiMapId: 1438,
      instance: 1,
      space: 'world',
      points: [
        [971.91, 9852.35],
        [1257.55, 10004.39],
      ],
    },
  ]);
  assert.deepEqual(walk.pins, [{ uiMapId: 1457, x: 0.5027, y: 0.7645, label: 'Tornado' }]);
  assert.equal(fp.points, undefined, 'a step with one .goto keeps it as its point only');
  assert.deepEqual(fp.elements, [
    { kind: 'fp', location: 'Thelsamar', text: 'Get the Thelsamar flight path' },
    { kind: 'text', text: 'Fly there if you have it' },
    { kind: 'deathskip', filter: 'Hunter' },
  ]);
  assert.deepEqual(report.ignored, { line: 1 });
});

test('a flight path step names a place that starts with "The" with one article, in RestedXP words or our own', () => {
  const cases = [
    ['.fp The Sepulcher >> Get the The Sepulcher flight path', 'Get the Sepulcher flight path'],
    ['.fp The Sepulcher', 'Get the Sepulcher flight path'],
    ['.fp The Crossroads', 'Get the Crossroads flight path'],
    ['.fp the Crossroads', 'Get the Crossroads flight path'],
    ['.fp Thelsamar', 'Get the Thelsamar flight path'],
    ['.fp Theramore', 'Get the Theramore flight path'],
    ['.fp Tarren Mill>> Get the Tarren Mill Flight Path', 'Get the Tarren Mill Flight Path'],
  ];
  for (const [line, want] of cases) {
    const { guide } = compileGuideText(['#name 1-2 Test', 'step', `    ${line}`].join('\n'));
    assert.equal(guide.steps[0].elements[0].text, want, line);
  }
  const { guide } = compileGuideText(
    [
      '#name 1-2 Test',
      'step',
      '    >>Talk to the The Sepulcher flight master',
      '    .fly The Sepulcher',
    ].join('\n'),
  );
  assert.equal(guide.steps[0].text, 'Talk to the Sepulcher flight master');
  assert.equal(
    guide.steps[0].elements[0].text,
    'Fly to The Sepulcher',
    'a place after a word other than "the" keeps its "The"',
  );
});

test('the rendered Lua loads in Lua and keeps quest ids as numbers', async () => {
  const lua = renderRouteLua(compileRoutes(rxp));
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  const guide = ns.GeneratedRoute.guides.find((g) => g.name === '1-6 Mulgore');
  assert.equal(guide.steps[1].elements[0].questId, 747);
  assert.equal(ns.GeneratedRoute.rxp.version, '4.11.35');
});

test("a faction's route holds its own guides and those for either faction, never the other faction's", () => {
  const guides = [
    { name: 'H', faction: 'Horde' },
    { name: 'A', faction: 'Alliance' },
    { name: 'Both' },
  ];
  assert.deepEqual(
    guidesFor(guides, 'Horde').map((g) => g.name),
    ['H', 'Both'],
  );
  assert.deepEqual(
    guidesFor(guides, 'Alliance').map((g) => g.name),
    ['A', 'Both'],
  );
});

test("a guide for both factions gives each side its own quest: the other side takes the twin its givers hold, or skips a step of one side's quests", () => {
  const ALLIANCE = 1 + 4 + 8 + 64 + 2 ** 32,
    HORDE = 2 + 16 + 32 + 128 + 2 ** 33;
  const quest = (id, name, races, givers) => [
    id,
    { id, name, races, starters: [givers], finishers: [givers + 1] },
  ];
  const quests = new Map([
    quest(1, 'Tailoring', ALLIANCE, 10),
    quest(2, 'Tailoring', HORDE, 10),
    quest(3, 'Boughs', ALLIANCE, 20),
    quest(4, 'Supplies', 2 ** 32, 30),
    quest(5, 'For all', 0, 40),
    quest(6, 'Tailoring', HORDE, 50),
  ]);
  const sides = new Map([
    [1, 'A'],
    [2, 'H'],
    [3, 'A'],
    [4, 'AH'],
    [5, 'AH'],
    [6, 'H'],
  ]);
  const { guide } = compileGuideText(
    [
      '#name 1-9 Shared',
      'step',
      '    .isQuestComplete 1',
      '    .turnin 1',
      'step << Mage/Priest',
      '    .accept 3',
      '    .target Belann',
      'step',
      '    .accept 3 << Mage',
      '    .accept 5',
      'step',
      '    .accept 4',
      'step',
      '    .isOnQuest 3',
      '    .accept 5',
      'step << Alliance Mage',
      '    .turnin 3',
    ].join('\n'),
  );
  sideQuests(guide, quests, sides);
  const short = (e) => `${e.kind}:${e.questId ?? e.name}${e.filter ? ` << ${e.filter}` : ''}`;
  assert.deepEqual(
    guide.steps.map((s) => [s.filter, s.guards.map(short), s.elements.map(short)]),
    [
      [
        undefined,
        ['isQuestComplete:1 << Alliance', 'isQuestComplete:2 << Horde'],
        ['turnin:1 << Alliance', 'turnin:2 << Horde'],
      ],
      ['Alliance (Mage/Priest)', [], ['accept:3', 'target:Belann']],
      [undefined, [], ['accept:3 << Alliance (Mage)', 'accept:5']],
      [undefined, [], ['accept:4']],
      [undefined, ['isOnQuest:3'], ['accept:5']],
      ['Alliance Mage', [], ['turnin:3']],
    ],
    'quest 4, one side in the races alone, a guard the other side never passes and a step the guide limits stay as they are',
  );
});

test("each faction's data is a LoadOnDemand addon needing Tauracle, its TOC listing the data files it holds, then Export.lua", (t) => {
  const root = mkdtempSync(join(tmpdir(), 'taur-route-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  assert.deepEqual(writeFactionData(root, 'Horde', 'Route.lua', 'local _, ns = ...\n'), [
    'Route.lua',
    'Export.lua',
  ]);
  const dir = join(root, 'Tauracle_RouteHorde');
  const toc = () => readFileSync(join(dir, 'Tauracle_RouteHorde.toc'), 'utf8').split('\n');
  assert.ok(toc().includes('## Interface: 16001'));
  assert.ok(toc().includes('## LoadOnDemand: 1'));
  assert.ok(toc().includes('## Dependencies: Tauracle'));
  assert.deepEqual(
    toc().filter((l) => l && !l.startsWith('#')),
    ['Route.lua', 'Export.lua'],
  );
  writeFactionData(root, 'Horde', 'Aggregate.lua', 'local _, ns = ...\n');
  assert.deepEqual(
    toc().filter((l) => l && !l.startsWith('#')),
    ['Route.lua', 'Aggregate.lua', 'Export.lua'],
  );
  assert.deepEqual(readdirSync(root), ['Tauracle_RouteHorde']);
  assert.deepEqual(readdirSync(dir).sort(), [
    'Aggregate.lua',
    'Export.lua',
    'Route.lua',
    'Tauracle_RouteHorde.toc',
  ]);
  assert.throws(() => writeFactionData(root, 'Horde', 'Other.lua', ''), /not a route data file/);
});

test("Export.lua hands the data the addon's own files set to Tauracle.RouteData:Receive", async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'taur-route-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const route = renderRouteLua({
    guides: guidesFor(compileRoutes(rxp).guides, 'Horde'),
    report: { version: 'v', hash: 'h' },
  });
  writeFactionData(root, 'Horde', 'Route.lua', route);
  const dir = join(root, 'Tauracle_RouteHorde');
  const file = (f) => readFileSync(join(dir, f), 'utf8');
  const { got } = await readGlobals(
    [
      'got = nil',
      'Tauracle = { RouteData = { Receive = function(_, data) got = data end } }',
      'local ns = {}',
      `assert(load([==[${file('Route.lua')}]==]))("Tauracle_RouteHorde", ns)`,
      `assert(load([==[${file('Export.lua')}]==]))("Tauracle_RouteHorde", ns)`,
    ].join('\n'),
    ['got'],
  );
  assert.deepEqual([...new Set(got.route.guides.map((g) => g.faction))], ['Horde']);
  assert.equal(got.aggregate, undefined);
});

test('zone names resolve to a uiMapId from the zone table comments; numbers, aliases and continents too', () => {
  const zones = zoneIds(
    [
      '    [215] = 1412, -- Mulgore',
      '    [221] = 1412, -- Camp Narache -> Mulgore',
      '    [1519] = 1453, -- Stormwind City',
    ].join('\n'),
  );
  assert.equal(zones.get('Mulgore'), 1412);
  assert.equal(zones.get('Camp Narache'), undefined, 'a subzone comment is not a zone name');
  const text = [
    '#name Zones',
    'step',
    '    .goto Mulgore,44.92,77.12',
    'step',
    '    .goto 2521,42.82,23.41',
    'step',
    '    .goto StormwindClassic,50,50',
    'step',
    '    .goto Kalimdor,40,50',
    'step',
    '    .goto Nowhere Land,10,10',
    'step',
    '    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12',
  ].join('\n');
  const { guide, report } = compileGuideText(text, { variant: 'standard', zones });
  assert.deepEqual(
    guide.steps.map((s) => s.point.uiMapId),
    [1412, 2521, 1453, 1414, undefined, 1412],
  );
  assert.deepEqual(guide.steps[0].point, {
    zone: 'Mulgore',
    zx: 0.4451,
    zy: 0.7754,
    uiMapId: 1412,
    space: 'map',
  });
  assert.equal(guide.steps[5].point.space, 'world');
  assert.deepEqual(
    { zone: report.zone, world: report.world, unresolved: report.unresolved },
    { zone: 5, world: 1, unresolved: 1 },
  );
  assert.deepEqual(report.unresolvedZones, { 'Nowhere Land': 1 });
});

test('guard arguments keep their number before a comment or label, and a coordinate typo keeps its leading number', () => {
  const text = [
    '#name Guards',
    'step',
    '    .isOnQuest 747 --The Hunt Begins',
    '    .maxlevel 11,BandarionKeepSkip',
    '    .goto 1411/1,-4214.45,-623.92.00',
  ].join('\n');
  const { guide } = compileGuideText(text);
  assert.deepEqual(guide.steps[0].guards, [
    { kind: 'isOnQuest', questId: 747 },
    { kind: 'maxlevel', level: 11 },
  ]);
  assert.equal(guide.steps[0].point.y, -623.92);
});

test('the 20-30 guides compile only with the Forever dump, keeping the quests it has and dropping the steps left empty', () => {
  assert.equal(
    compileRoutes(rxp).guides.some((g) => g.name === '20-23 Stonetalon'),
    false,
  );
  assert.equal(compileRoutes(rxp).report.extraSkipped, 1);
  const { guides, report } = compileRoutes(rxp, { questIds: new Set([747]) });
  const guide = guides.find((g) => g.name === '20-23 Stonetalon');
  assert.deepEqual(
    guide.steps.map((s) => s.elements.map((e) => `${e.kind}:${e.questId ?? e.text}`)),
    [['accept:747'], ['text:Salute the guard']],
  );
  assert.equal(guide.dropped, 2, 'the TBC-only turn-in and the Silvermoon City step');
  assert.equal(report.dropped, 2);
  assert.equal(
    report.unresolved,
    0,
    'a zone Forever lacks drops its step instead of failing the build',
  );
  assert.deepEqual(report.unknown, { frobnicate: 1 });
});

test('a guide whose next guide is missing continues into the 20-30 guides; their own ends link only onward and never past the top', () => {
  const { guides } = compileRoutes(rxp, { questIds: new Set([747]) });
  const next = (name) => guides.find((g) => g.name === name).next;
  assert.equal(
    next('1-6 Mulgore'),
    '6-12 Mulgore;20-23 Stonetalon;23-30 Hillsbrad;24-27 Hillsbrad JJ',
  );
  assert.equal(next('20-23 Stonetalon'), '23-27 Paid Guide;23-30 Hillsbrad;24-27 Hillsbrad JJ');
  assert.equal(next('23-30 Hillsbrad'), 'Synthetic Horde 30-45\\30-33 Arathi');
  assert.equal(next('24-27 Hillsbrad JJ'), '27-30 Paid Guide JJ');
  assert.equal(next('1-13 Mulgore'), undefined, 'the survival guide stays as written');
  assert.deepEqual(factionSummary(guides).Horde, { guides: 4, maxLevel: 30, dropped: 2 });
});

test('rendering refuses a value that is not a finite number, which Lua would read as nil', () => {
  assert.throws(
    () =>
      renderRouteLua({
        guides: [{ steps: [{ guards: [{ kind: 'maxlevel', level: NaN }] }] }],
        report: { version: 'v', hash: 'h' },
      }),
    /not a finite number/,
  );
});

test('a collect keeps its item, count and objFlags, names no objective, and is a hint when its flags disable the checkbox', () => {
  const { guide } = compileGuideText(
    [
      '#name Collect',
      'step',
      '    .collect 2495,1,786,1 --Collect Walking Stick (1)',
      '    .collect 5022,1,850,4',
      '    .collect 4890,3,857,3',
      '    .collect 5877,1,1148',
      '    .collect 5165,3,905,7,3',
      '    .collect 2251,6,93,1,-1',
      '    .collect 769,50,2178,1,0x21,cooking',
      '    .disablecheckbox << !Druid',
      '    .collect 2589,10',
    ].join('\n'),
  );
  assert.deepEqual(guide.steps[0].elements, [
    { kind: 'complete', questId: 786, item: 2495, count: 1, objFlags: 1 },
    { kind: 'complete', questId: 850, item: 5022, count: 1, objFlags: 4 },
    { kind: 'complete', questId: 857, item: 4890, count: 3, objFlags: 3 },
    { kind: 'complete', questId: 1148, item: 5877, count: 1, objFlags: 0 },
    { kind: 'collect', questId: 905, item: 5165, count: 3 },
    { kind: 'collect', questId: 93, item: 2251, count: 6 },
    { kind: 'collect', questId: 2178, item: 769, count: 50 },
    { kind: 'nocount', filter: '!Druid' },
  ]);
});

test('.complete keeps its partial target, and a negative quest id is the same quest when it is in the log', () => {
  const { guide } = compileGuideText(
    [
      '#name Complete',
      'step',
      '    .complete 549,1,7 --Kill Syndicate Rogue (x10)',
      '    .complete -1148,2',
      '    .complete 380,1,0',
    ].join('\n'),
  );
  assert.deepEqual(guide.steps[0].elements, [
    { kind: 'complete', questId: 549, objective: 1, objMax: 7 },
    { kind: 'complete', questId: 1148, objective: 2, skipIfMissing: true },
    { kind: 'complete', questId: 380, objective: 1 },
  ]);
});

test('every instruction line is the step text, a filtered one as textIf; #optional and .goto keep their filters', () => {
  const { guide } = compileGuideText(
    [
      '#name Text',
      'step',
      '    #optional << Undead',
      '    >>Talk to Hagar',
      '    >>Buy a [Bow] from him << Hunter',
      '    *Equip the [Bow]',
      '    .goto Durotar,10,20 << Warlock',
      '    .goto Durotar,30,40',
      'step',
      '    >>Talk to Gadrin',
      '    >>Then talk to Vornal',
    ].join('\n'),
  );
  const [first, second] = guide.steps;
  assert.equal(first.text, 'Talk to Hagar Equip the [Bow]');
  assert.deepEqual(first.textIf, [
    { value: 'Talk to Hagar' },
    { value: 'Buy a [Bow] from him', filter: 'Hunter' },
    { value: 'Equip the [Bow]' },
  ]);
  assert.deepEqual(first.optionalIf, [{ filter: 'Undead' }]);
  assert.equal(first.optional, undefined);
  assert.deepEqual(
    first.gotoIf.map((g) => [g.filter, g.point.zx]),
    [
      ['Warlock', 0.1],
      [undefined, 0.3],
    ],
  );
  assert.equal(second.text, 'Talk to Gadrin Then talk to Vornal');
});

test('a #sticky step moves to just before the step that #requires it, or before a step that names its quest', () => {
  const step = (lines) => ['step', ...lines.map((l) => `    ${l}`)];
  const steps = placeSticky(
    compileGuideText(
      [
        '#name Sticky',
        ...step(['#sticky', '#label Kobolds', '.complete 1153,1']),
        ...step(['.complete 4821,1']),
        ...step(['#requires Kobolds', '.complete 4841,1']),
        ...step(['#sticky', '#label Swarm', '.accept 1148']),
        ...step(['.complete 1148,1']),
        ...step(['#requires Swarm', '.turnin 1147']),
        ...step(['#sticky', '.complete 19,1']),
        ...step(['.complete 20,1']),
      ].join('\n'),
    ).guide.steps.map((s, i) => ({ ...s, n: i + 1 })),
  );
  assert.deepEqual(
    steps.map((s) => s.n),
    [2, 1, 3, 4, 5, 6, 8, 7],
  );
});

test('a step RestedXP holds only for the player to arrive finishes the scripted quest it guards; delivery and pass-through gotos do not', () => {
  const { guide } = compileGuideText(
    [
      '#name Arrive',
      'step',
      '    >>Jump off the platform',
      '    .goto Thousand Needles,26.4,32.6,15',
      '    .isOnQuest 1149',
      'step',
      '    >>Talk to Tal',
      '    .goto Durotar,10,20,15',
      '    .isOnQuest 95350',
      'step',
      '    .goto Durotar,10,20,15,0',
      '    .isOnQuest 1150',
      'step',
      '    .turnin 1149',
    ].join('\n'),
  );
  arrivalQuests(
    guide,
    new Map([
      [1149, { special: 2, objectives: [] }],
      [95350, { special: 0, objectives: [] }],
      [1150, { special: 2, objectives: [] }],
    ]),
  );
  assert.deepEqual(
    guide.steps.map((s) => s.elements.filter((e) => e.kind === 'complete')),
    [[{ kind: 'complete', questId: 1149, objective: 1 }], [], [], []],
  );
});
