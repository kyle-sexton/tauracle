import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { auditFaction, defaultFrames } from '../tools/route-audit.mjs';
import { compileInstalled, readQuestData } from '../tools/route.mjs';
import { onMaps, readEntrances } from '../tools/data/quests.mjs';
import { addonRoot, loadConfig, repoRoot } from '../tools/config.mjs';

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
const noCompile = !frames ? 'missing the db2 UiMap tables' : !wowAddons || !existsSync(join(wowAddons, 'RXPGuides')) ? 'RXPGuides not installed'
  : !existsSync(join(store, 'npc.jsonl')) ? 'missing the Forever store' : !existsSync(questDir) ? 'missing data/quests' : false;

let compiled;
const guides = () => (compiled ??= compileInstalled(wowAddons, readQuestData(questDir), { frames })).guides;
const stepOf = (name, variant, n) => {
  const g = guides().find((x) => x.name === name && x.variant === variant);
  return g.steps.find((s, i) => (s.n ?? i + 1) === n);
};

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
const storeMaps = (kind, id) => [...new Set((storeRecord(kind, id)?.fields.spawns ?? []).map((s) => s.uiMapId))];
const questieMaps = (id) => [...new Set((questieNpc(id)?.points ?? []).map((p) => p.uiMapId))];

test('a guide point written on a neighbor map compiles onto the map QuestieDB and the store put its NPC on', { skip: noCompile }, () => {
  const cases = [
    ['15-18 Darkshore', 'survival', 115, 3661, 'Balthule Shadowstrike, written on Winterspring'],
    ['15-18 Darkshore', 'survival', 120, 6667, 'Gelkak Gyromast, written on Winterspring'],
    ['16-19 Darkshore', 'standard', 66, 2912, 'Chief Archaeologist Greywhisker, written on Teldrassil'],
    ['26-30 Ashenvale / Thousand Needles', 'standard', 97, 12576, 'Grish Longrunner, written on The Barrens'],
  ];
  for (const [guide, variant, n, npcId, what] of cases) {
    const both = questieMaps(npcId).filter((m) => storeMaps('npc', npcId).includes(m));
    assert.equal(both.length, 1, `${what}: QuestieDB ${questieMaps(npcId)} and the store ${storeMaps('npc', npcId)} agree on one map`);
    assert.equal(stepOf(guide, variant, n).point.uiMapId, both[0], what);
  }
});

test('a guide point the store puts on its own map keeps it, though QuestieDB names the neighbor', { skip: noCompile }, () => {
  const sapphires = stepOf('20-23 Stonetalon / The Barrens', 'standard', 192);
  const onAshenvale = (sapphires.points ?? []).filter((p) => p.uiMapId === 1440).length;
  assert.equal((sapphires.points ?? []).filter((p) => p.uiMapId === 1439).length, 0, 'no Blackfathom tunnel waypoint moves onto Darkshore');
  assert.ok(onAshenvale > 0, `waypoints on Ashenvale ${onAshenvale}`);
});

test("a step's target list gains the quest giver QuestieDB names when the guide's targets name none of them", { skip: noCompile }, () => {
  const targets = (s) => s.elements.filter((e) => e.kind === 'target').map((e) => e.name);
  const hunter = targets(stepOf('28-30 Thousand Needles JJ', 'standard', 7));
  for (const id of [10539, 10377]) assert.ok(hunter.includes(questieNpc(id).name), `${questieNpc(id).name} in ${hunter}`);
  assert.equal(hunter[0], 'Magistrix Elosai', "the guide's own targets stay first");
  const marleth = targets(stepOf('1-10 ADV Dun Morogh Gnome Mage AoE', 'standard', 107));
  assert.ok(marleth.includes(questieNpc(1375).name), `${marleth}`);
  const islander = targets(stepOf('28-30 Thousand Needles JJ', 'standard', 85));
  assert.ok(!islander.some((t) => /Kelv/.test(t)), `no Alliance giver on a Horde step: ${islander}`);
});

test('an area no client map holds stands at its entrances', () => {
  const entrances = new Map([[2257, [{ uiMapId: 1453, x: 69.12, y: 30.76 }, { uiMapId: 1455, x: 78, y: 51.4 }]]]);
  const areaToMap = new Map([[1537, 1455]]);
  assert.deepEqual(onMaps({ 2257: [[-1, -1]], 1537: [[30, 40]] }, areaToMap, entrances), { 1453: [[69.12, 30.76]], 1455: [[30, 40], [78, 51.4]] });
  assert.deepEqual(onMaps({ 2257: [[-1, -1]] }, areaToMap), {}, 'without an entrance the area is dropped');
});

const UNMAPPED = (() => {
  const csv = join(repoRoot, 'data', 'web-cache', '.raw', 'wago.tools', 'db2_UiMapAssignment_csv_build=1.60.1.71309.html');
  return existsSync(csv) ? readFileSync(csv, 'utf8') : null;
})();

test('the Deeprun Tram entrances stand where RestedXP enters the tram, the client having no map of it', { skip: !frames || !UNMAPPED ? 'missing the db2 tables' : false }, () => {
  const mapIds = UNMAPPED.split('\n').slice(5).map((l) => l.split(',')[13]).filter(Boolean);
  assert.ok(!mapIds.includes('369'), 'no UiMapAssignment row places map 369 (the Deeprun Tram)');
  const [sw, iron] = readEntrances().get(2257);
  const yards = (p, wy, wx) => {
    const w = frames.toWorld(p.uiMapId, p.x / 100, p.y / 100);
    return Math.hypot(w.x - wy, w.y - wx);
  };
  assert.ok(yards(sw, 522.0, -8352.101) < 3, 'Stormwind: .goto 1453/0,522.000,-8352.101 >>Enter the Deeprun Tram');
  assert.ok(yards(iron, -1330.28, -4840.43) < 3, 'Ironforge: .goto 1455/0,-1330.28,-4840.430 >>Enter the Deeprun Tram');
});

const need = ['Tauracle_Data/Quests.lua', 'Tauracle/Generated/Plan.lua', 'Tauracle_RouteAlliance/Route.lua'].map((f) => join(addonRoot, f)).filter((f) => !existsSync(f));
const noData = !frames ? 'missing the db2 UiMap tables' : need.length ? `missing ${need.join(', ')}` : false;

const luaOf = (v) => {
  if (Array.isArray(v)) return `{${v.map(luaOf).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).map(([k, x]) => `[${/^-?\d+$/.test(k) ? k : JSON.stringify(k)}]=${luaOf(x)}`).join(',')}}`;
  return v === null || v === undefined ? 'nil' : typeof v === 'string' ? JSON.stringify(v) : String(v);
};

async function auditSteps(faction, guideName, from, to) {
  const { readGlobals } = await import('../tools/lua.mjs');
  const src = readFileSync(join(addonRoot, `Tauracle_Route${faction}`, 'Route.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${src}]==]))("x", ns)`, ['ns']);
  const guide = ns.GeneratedRoute.guides.find((g) => g.name === guideName);
  const steps = guide.steps.filter((s, i) => (s.n ?? i + 1) >= from && (s.n ?? i + 1) <= to);
  return auditFaction(faction, { routes: `{ { source = "route", guides = { ${luaOf({ ...guide, steps })} } } }`, frames, threat: false });
}

test('the Deeprun Rat Roundup steps lead to the tram from Ironforge on the real Tauracle_Data', { skip: noData }, async () => {
  const { findings } = await auditSteps('Alliance', '5-11 Dun Morogh', 245, 248);
  assert.deepEqual(findings.map((f) => `${f.kind} #${f.step} ${f.element} ${f.questId}`), []);
});

test('an accept the guide gives the other faction is no misdirection of this one', { skip: noData }, async () => {
  const { findings } = await auditSteps('Alliance', '9-13 Zephras Isle', 29, 29);
  assert.deepEqual(findings.filter((f) => f.kind === 'quest-other-faction').map((f) => f.questId), []);
});
