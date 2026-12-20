import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { auditFaction, defaultFrames, questieIndex, settle } from '../tools/route-audit.mjs';
import { compileInstalled, readQuestData, routeQuestIds } from '../tools/route.mjs';
import { onMaps, questItemObjects, readEntrances } from '../tools/data/quests.mjs';
import { addonRoot, loadConfig, repoRoot } from '../tools/config.mjs';
import { skipIf } from './skip-if.mjs';

const frames = defaultFrames();
const wowAddons = (() => {
  try {
    return join(loadConfig().wowRoot, 'Interface', 'AddOns');
  } catch {
    return null;
  }
})();
const store = join(repoRoot, 'data', 'forever', 'store');
const questDir = join(repoRoot, 'data', 'quests');
const noCompile = !frames
  ? 'missing the db2 UiMap tables'
  : !wowAddons || !existsSync(join(wowAddons, 'RXPGuides'))
    ? 'RXPGuides not installed'
    : !existsSync(join(store, 'npc.jsonl'))
      ? 'missing the Forever store'
      : !existsSync(questDir)
        ? 'missing data/quests'
        : false;

let compiled;
const guides = () => {
  compiled ??= compileInstalled(wowAddons, readQuestData(questDir), { frames });
  return compiled.guides;
};
const stepOf = (name, variant, n) => {
  const g = guides().find((x) => x.name === name && x.variant === variant);
  return g.steps.find((s, i) => (s.n ?? i + 1) === n);
};

const stepsNaming = (name, variant, npc) =>
  guides()
    .find((x) => x.name === name && x.variant === variant)
    .steps.filter((s) => s.elements.some((e) => e.kind === 'target' && e.name === npc));

const storeRecord = (kind, id) => {
  for (const line of readFileSync(join(store, `${kind}.jsonl`), 'utf8').split('\n')) {
    if (line.startsWith(`{"id":${id},`)) return JSON.parse(line);
  }
  return null;
};
const questieNpc = (id) => {
  for (const faction of ['Alliance', 'Horde']) {
    for (const rows of readQuestData(questDir, faction)) {
      const n = (rows.npcs ?? []).find((x) => x.id === id);
      if (n) return n;
    }
  }
  return null;
};
const storeMaps = (kind, id) => [
  ...new Set((storeRecord(kind, id)?.fields.spawns ?? []).map((s) => s.uiMapId)),
];
const questieMaps = (id) => [...new Set((questieNpc(id)?.points ?? []).map((p) => p.uiMapId))];

test(
  "the route's quest ids are the same without the client map frames, which the consensus leaves out",
  skipIf(noCompile),
  () => {
    const ids = routeQuestIds(guides());
    assert.ok(ids.length > 1000);
    assert.deepEqual(
      routeQuestIds(compileInstalled(wowAddons, readQuestData(questDir), { frames: null }).guides),
      ids,
    );
  },
);

test(
  'a guide point written on a neighbor map compiles onto the map QuestieDB and the store put its NPC on',
  skipIf(noCompile),
  () => {
    const cases = [
      ['15-18 Darkshore', 'survival', 3661, 'Balthule Shadowstrike, written on Winterspring'],
      ['15-18 Darkshore', 'survival', 6667, 'Gelkak Gyromast, written on Winterspring'],
      [
        '16-19 Darkshore',
        'standard',
        2912,
        'Chief Archaeologist Greywhisker, written on Teldrassil',
      ],
      [
        '26-30 Ashenvale / Thousand Needles',
        'standard',
        12576,
        'Grish Longrunner, written on The Barrens',
      ],
    ];
    for (const [guide, variant, npcId, what] of cases) {
      const both = questieMaps(npcId).filter((m) => storeMaps('npc', npcId).includes(m));
      assert.equal(
        both.length,
        1,
        `${what}: QuestieDB ${questieMaps(npcId)} and the store ${storeMaps('npc', npcId)} agree on one map`,
      );
      const steps = stepsNaming(guide, variant, questieNpc(npcId).name).filter((s) => s.point);
      assert.ok(steps.length > 0, `${what}: ${guide} has a step with a place for it`);
      assert.deepEqual([...new Set(steps.map((s) => s.point.uiMapId))], both, what);
    }
  },
);

test(
  'a guide point the store puts on its own map keeps it, though QuestieDB names the neighbor',
  skipIf(noCompile),
  () => {
    const sapphires = stepOf('20-23 Stonetalon / The Barrens', 'standard', 192);
    const onAshenvale = (sapphires.points ?? []).filter((p) => p.uiMapId === 1440).length;
    assert.equal(
      (sapphires.points ?? []).filter((p) => p.uiMapId === 1439).length,
      0,
      'no Blackfathom tunnel waypoint moves onto Darkshore',
    );
    assert.ok(onAshenvale > 0, `waypoints on Ashenvale ${onAshenvale}`);
  },
);

test(
  "a step's target list gains the quest giver QuestieDB names when the guide's targets name none of them",
  skipIf(noCompile),
  () => {
    const targets = (s) => s.elements.filter((e) => e.kind === 'target').map((e) => e.name);
    const hunter = targets(stepOf('28-30 Thousand Needles JJ', 'standard', 7));
    for (const id of [10539, 10377])
      assert.ok(hunter.includes(questieNpc(id).name), `${questieNpc(id).name} in ${hunter}`);
    assert.equal(hunter[0], 'Magistrix Elosai', "the guide's own targets stay first");
    const marleth = targets(stepOf('1-10 ADV Dun Morogh Gnome Mage AoE', 'standard', 107));
    assert.ok(marleth.includes(questieNpc(1375).name), `${marleth}`);
    const islander = targets(stepOf('28-30 Thousand Needles JJ', 'standard', 85));
    assert.ok(
      !islander.some((t) => /Kelv/.test(t)),
      `no Alliance giver on a Horde step: ${islander}`,
    );
  },
);

test('an area no client map holds stands at its entrances', () => {
  const entrances = new Map([
    [
      2257,
      [
        { uiMapId: 1453, x: 69.12, y: 30.76 },
        { uiMapId: 1455, x: 78, y: 51.4 },
      ],
    ],
  ]);
  const areaToMap = new Map([[1537, 1455]]);
  assert.deepEqual(onMaps({ 2257: [[-1, -1]], 1537: [[30, 40]] }, areaToMap, entrances), {
    1453: [[69.12, 30.76]],
    1455: [
      [30, 40],
      [78, 51.4],
    ],
  });
  assert.deepEqual(
    onMaps({ 2257: [[-1, -1]] }, areaToMap),
    {},
    'without an entrance the area is dropped',
  );
});

const UNMAPPED = (() => {
  const csv = join(
    repoRoot,
    'data',
    'web-cache',
    '.raw',
    'wago.tools',
    'db2_UiMapAssignment_csv_build=1.60.1.71309.html',
  );
  return existsSync(csv) ? readFileSync(csv, 'utf8') : null;
})();

test(
  'the Deeprun Tram entrances stand where RestedXP enters the tram, the client having no map of it',
  skipIf(!frames || !UNMAPPED ? 'missing the db2 tables' : false),
  () => {
    const mapIds = UNMAPPED.split('\n')
      .slice(5)
      .map((l) => l.split(',')[13])
      .filter(Boolean);
    assert.ok(!mapIds.includes('369'), 'no UiMapAssignment row places map 369 (the Deeprun Tram)');
    const [sw, iron] = readEntrances().get(2257);
    const yards = (p, wy, wx) => {
      const w = frames.toWorld(p.uiMapId, p.x / 100, p.y / 100);
      return Math.hypot(w.x - wy, w.y - wx);
    };
    assert.ok(
      yards(sw, 522.0, -8352.101) < 3,
      'Stormwind: .goto 1453/0,522.000,-8352.101 >>Enter the Deeprun Tram',
    );
    assert.ok(
      yards(iron, -1330.28, -4840.43) < 3,
      'Ironforge: .goto 1455/0,-1330.28,-4840.430 >>Enter the Deeprun Tram',
    );
  },
);

const need = [
  'Tauracle_Data/Quests.lua',
  'Tauracle/Generated/Plan.lua',
  'Tauracle_RouteAlliance/Route.lua',
]
  .map((f) => join(addonRoot, f))
  .filter((f) => !existsSync(f));
const noData = !frames
  ? 'missing the db2 UiMap tables'
  : need.length
    ? `missing ${need.join(', ')}`
    : false;

const luaOf = (v) => {
  if (Array.isArray(v)) return `{${v.map(luaOf).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^-?\d+$/.test(k) ? k : JSON.stringify(k)}]=${luaOf(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

async function auditSteps(faction, guideName, from, to, variant) {
  const { readGlobals } = await import('../tools/lua.mjs');
  const src = readFileSync(join(addonRoot, `Tauracle_Route${faction}`, 'Route.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${src}]==]))("x", ns)`, ['ns']);
  const guide = ns.GeneratedRoute.guides.find(
    (g) => g.name === guideName && (!variant || g.variant === variant),
  );
  const steps = guide.steps.filter((s, i) => (s.n ?? i + 1) >= from && (s.n ?? i + 1) <= to);
  return auditFaction(faction, {
    routes: `{ { source = "route", guides = { ${luaOf({ ...guide, steps })} } } }`,
    frames,
    threat: false,
  });
}

test(
  'the Deeprun Rat Roundup steps lead to the tram from Ironforge on the real Tauracle_Data',
  skipIf(noData),
  async () => {
    const { findings } = await auditSteps('Alliance', '5-11 Dun Morogh', 245, 248);
    assert.deepEqual(
      findings.map((f) => `${f.kind} #${f.step} ${f.element} ${f.questId}`),
      [],
    );
  },
);

test(
  'an accept the guide gives the other faction is no misdirection of this one',
  skipIf(noData),
  async () => {
    const { findings } = await auditSteps('Alliance', '9-13 Zephras Isle', 29, 29);
    assert.deepEqual(
      findings.filter((f) => f.kind === 'quest-other-faction').map((f) => f.questId),
      [],
    );
  },
);

const kinds = (findings) => findings.map((f) => `${f.kind} #${f.step} ${f.element} ${f.questId}`);

const ROHAN_PAGE = join(
  repoRoot,
  'data',
  'web-cache',
  '.raw',
  'www.wowhead.com',
  'forever_quest=5639.html',
);
test(
  'Desperate Prayer ends at High Priest Rohan, as Wowhead logs the Forever change, and the step names no far giver',
  skipIf(noData || noCompile || (!existsSync(ROHAN_PAGE) && `missing ${ROHAN_PAGE}`)),
  async () => {
    assert.ok(
      storeRecord('quest', 5639).fields.extra.envChangeLines.includes(
        'Quest givers: adds Ends at High Priest Rohan',
      ),
    );
    const page = readFileSync(ROHAN_PAGE, 'utf8');
    const ends = [...page.matchAll(/"point":"end","name":"([^"]+)"[^}]*"id":(\d+)/g)].map((m) => [
      m[1],
      Number(m[2]),
    ]);
    assert.deepEqual(
      ends.find(([name]) => name === 'High Priest Rohan'),
      ['High Priest Rohan', 11406],
    );
    const end = JSON.parse(
      readFileSync(join(repoRoot, 'data', 'overrides', 'quests.json'), 'utf8'),
    )['5639'].end.value;
    assert.equal(end.id, 11406);
    const targets = stepOf('5-11 Dun Morogh', 'standard', 237)
      .elements.filter((e) => e.kind === 'target')
      .map((e) => e.name);
    assert.deepEqual(
      targets,
      ['High Priest Rohan'],
      'Laurena stands in Stormwind, not at the Ironforge step',
    );
    const { findings } = await auditSteps('Alliance', '5-11 Dun Morogh', 237, 237);
    assert.deepEqual(kinds(findings), []);
  },
);

test(
  "Next Step's seed spot gives way where the objective's data places outvote it",
  skipIf(noData),
  async () => {
    const { findings } = await auditSteps('Alliance', '13-15 Westfall', 4, 35, 'standard');
    assert.deepEqual(
      kinds(findings).filter((k) => k.startsWith('seed-spot-off')),
      [],
    );
    const sentinels = await auditSteps('Alliance', '6-11 Teldrassil', 249, 258);
    assert.deepEqual(
      kinds(sentinels.findings).filter((k) => k.startsWith('seed-spot-off')),
      [],
    );
  },
);

test(
  'an objective arrow from the guide point finds the spawn beside it among many',
  skipIf(noData),
  async () => {
    const raptors = await auditSteps('Horde', '15-19 The Barrens', 227, 227, 'survival');
    assert.deepEqual(kinds(raptors.findings), []);
    const bears = await auditSteps('Alliance', '14-16 Darkshore', 27, 27);
    assert.deepEqual(kinds(bears.findings), []);
    const cones = await auditSteps('Alliance', '6-11 Teldrassil', 76, 76);
    assert.deepEqual(kinds(cones.findings), []);
  },
);

test(
  'a giver the step names in any of its targets is the one the arrow leads to',
  skipIf(noData || noCompile),
  async () => {
    const s = stepOf('6-11 Elwynn Forest', 'survival', 107);
    assert.deepEqual(
      s.elements.filter((e) => e.kind === 'target').map((e) => e.name),
      ['Ilsa Corbin', 'Lyria Du Lac'],
    );
    const { findings } = await auditSteps('Alliance', '6-11 Elwynn Forest', 107, 107, 'survival');
    assert.deepEqual(kinds(findings), []);
  },
);

test(
  "a patrolling NPC whose walk passes the guide's waypoints is no giver misdirection",
  skipIf(noData),
  async () => {
    for (const [faction, guide, n, variant] of [
      ['Horde', '12-17 The Barrens', 102, 'standard'],
      ['Alliance', '14-16 Darkshore', 123],
      ['Alliance', '11-13 Loch Modan (Dwarf/Gnome)', 6, 'survival'],
    ]) {
      const { findings } = await auditSteps(faction, guide, n, n, variant);
      assert.deepEqual(kinds(findings), [], `${guide} #${n}`);
    }
  },
);

test(
  "QuestieDB's own walk and objective settle a spot against the guide",
  skipIf(noData),
  async () => {
    const questie = questieIndex(join(repoRoot, 'data', 'quests', 'Alliance'));
    const vagash = await auditSteps('Alliance', '14-16 Loch Modan', 35, 35);
    assert.deepEqual(
      settle(vagash.findings, questie, frames).map((f) => `${f.kind} ${f.wrong}`),
      ['giver-off guide'],
      'the guide points where to kite Vagash, not where he walks',
    );
    const sleeper = await auditSteps('Alliance', '20-21 Darkshore/Ashenvale', 53, 53, 'survival');
    assert.deepEqual(
      settle(sleeper.findings, questie, frames).map((f) => `${f.kind} ${f.wrong}`),
      ['objective-off guide'],
      'Forever ends the escort at his bag in Darkshore',
    );
  },
);

test(
  'a turn-in at an object leads to it, and a step no source places has no arrow to miss',
  skipIf(noData),
  async () => {
    const glaive = await auditSteps('Alliance', '12-18 Darkshore Mage AoE', 112, 114);
    assert.deepEqual(kinds(glaive.findings), []);
    const spells = await auditSteps('Alliance', '1-6 Shadowglen', 67, 67);
    const alliance = questieIndex(join(repoRoot, 'data', 'quests', 'Alliance'));
    assert.deepEqual(
      settle(spells.findings, alliance, frames).map((f) => `${f.kind} ${f.wrong}`),
      ['no-arrow nowhere'],
    );
    const fish = await auditSteps('Horde', '6-12 Mulgore', 228, 228);
    const horde = questieIndex(join(repoRoot, 'data', 'quests', 'Horde'));
    assert.deepEqual(
      settle(fish.findings, horde, frames).map((f) => `${f.kind} ${f.wrong}`),
      ['no-arrow nowhere'],
    );
  },
);

test(
  'a waypoint the store puts in Westfall alone, with QuestieDB beside it, compiles onto Westfall',
  skipIf(noCompile || noData),
  async () => {
    const { findings } = await auditSteps('Alliance', '13-15 Westfall', 7, 8, 'standard');
    assert.deepEqual(
      kinds(findings),
      [],
      'no zone crossing between the waypoint and Furlbrow 56 yards on',
    );
    assert.equal(stepOf('13-15 Westfall', 'standard', 7).point.uiMapId, 1436);
    assert.equal(
      stepOf('10-12 Tirisfal (Orc/Troll)', 'standard', 70).point.uiMapId,
      1420,
      'a store split between Tirisfal and Undercity moves nothing',
    );
  },
);

test(
  "a quest item drops only from the objects Wowhead's Forever page lists, so the Blood Shard arrow stays with the Barrens Bristlebacks",
  skipIf(noData || noCompile),
  async () => {
    const shard = storeRecord('item', 5075);
    const listed = shard.fields.sources.filter((s) => s.kind === 'object').map((s) => s.id);
    assert.deepEqual(
      listed,
      [3763, 3764],
      'the Forever page names the Barrens Copper and Tin Veins only',
    );
    assert.deepEqual(questItemObjects(shard, [1731, 1732, 3763, 3764]), [3763, 3764]);
    assert.equal(
      questItemObjects(storeRecord('item', 2592), [1721, 2849]),
      undefined,
      'a trade good keeps every QuestieDB object',
    );
    const { findings } = await auditSteps(
      'Horde',
      '19-23 Stonetalon/Barrens/Ashenvale',
      122,
      123,
      'survival',
    );
    const questie = questieIndex(join(repoRoot, 'data', 'quests', 'Horde'));
    assert.deepEqual(
      settle(findings, questie, frames).map((f) => `${f.kind} ${f.wrong}`),
      ['objective-off guide'],
      'the arrow leads to a Bristleback, not across into Mulgore for a vein Forever does not list',
    );
  },
);
