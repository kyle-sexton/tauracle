import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { compileGuideText, compileRoutes, renderRouteLua, zoneIds } from '../tools/route.mjs';
import { readGlobals } from '../tools/lua.mjs';

const rxp = join(import.meta.dirname, 'fixtures', 'addons', 'RXPGuides');

test('only the route files GuideList-forever.xml lists are parsed; dungeon and non-route files are skipped', () => {
  const { report } = compileRoutes(rxp);
  assert.deepEqual({ listed: report.listed, skipped: report.skipped, parsed: report.parsed }, { listed: 5, skipped: 3, parsed: 2 });
  assert.equal(report.version, '4.11.35');
  assert.match(report.hash, /^[0-9a-f]{16}$/);
});

test('a guide keeps its name, next guide, faction, default races and variant', () => {
  const { guides } = compileRoutes(rxp);
  const standard = guides.find((g) => g.name === '1-6 Mulgore');
  assert.deepEqual({ next: standard.next, faction: standard.faction, defaultfor: standard.defaultfor, variant: standard.variant },
    { next: '6-12 Mulgore', faction: 'Horde', defaultfor: 'Tauren', variant: 'standard' });
  assert.equal(guides.find((g) => g.name === '1-13 Mulgore').variant, 'survival');
});

test('each line becomes an element with its own filter, and a step keeps its guards and tags', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  assert.equal(steps[0].filter, '!Tauren');
  assert.equal(steps[0].completewith, 'next');
  const talk = steps[1];
  assert.deepEqual(talk.elements.filter((e) => e.kind === 'accept').map((e) => [e.questId, e.filter ?? null]), [[747, null], [752, 'Druid'], [9999, 'Orc']]);
  assert.deepEqual(talk.point, { uiMapId: 1412, instance: 1, x: -259.85, y: -2914.28, zone: 'Mulgore', zx: 0.4492, zy: 0.7712, space: 'world' });
  assert.equal(talk.text, 'Talk to Grull Hawkwind');
  assert.deepEqual(steps[2].guards, [{ kind: 'isOnQuest', questId: 747 }]);
  assert.equal(steps[2].optional, true);
  assert.deepEqual(steps[2].elements, [{ kind: 'xp', level: 3, xp: 1150, text: 'Grind to 1150+/1400xp' }]);
});

test('.xp <N,1 and .xp >N,1 are level guards on the step; .xp N-M is a checkpoint M xp short of level N', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  const turnin = steps[steps.length - 1];
  assert.deepEqual(turnin.guards, [{ kind: 'minlevel', level: 5 }, { kind: 'belowlevel', level: 20, xp: 500 }]);
  assert.deepEqual(turnin.elements.filter((e) => e.kind === 'xp'), [
    { kind: 'xp', level: 5, text: 'Grind to level 5' },
    { kind: 'xp', level: 6, xp: -400, text: 'Grind until you are 400xp away from level 6' },
  ]);
  assert.equal(compileRoutes(rxp).report.ignored.xp, undefined);
});

test('warnings keep their text without colour codes; acting directives become text only', () => {
  const steps = compileRoutes(rxp).guides.find((g) => g.name === '1-6 Mulgore').steps;
  const kill = steps[3];
  assert.deepEqual(kill.warnings, ['Be careful! Elder Plainstriders hit hard']);
  assert.deepEqual(kill.elements.map((e) => e.kind), ['complete', 'text']);
  assert.equal(kill.elements[1].text, 'Train Healing Touch');
  const survival = compileRoutes(rxp).guides.find((g) => g.name === '1-13 Mulgore');
  assert.deepEqual(survival.steps[1].warnings, ['Be careful of Bristleback Quilboars in packs']);
});

test('steps for other seasons are dropped, unknown directives are counted, and every directive is accounted for', () => {
  const { guides, report } = compileRoutes(rxp);
  const ids = guides.flatMap((g) => g.steps.flatMap((s) => s.elements.map((e) => e.questId))).filter(Boolean);
  assert.ok(!ids.includes(8888), 'Season of Discovery step dropped');
  assert.deepEqual(report.unknown, { frobnicate: 1 });
  assert.ok(report.ignored.target >= 1 && report.ignored.mob >= 1);
  assert.equal(report.world, 3);
});

test('the rendered Lua loads in Lua and keeps quest ids as numbers', async () => {
  const lua = renderRouteLua(compileRoutes(rxp));
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  const guide = ns.GeneratedRoute.guides.find((g) => g.name === '1-6 Mulgore');
  assert.equal(guide.steps[1].elements[0].questId, 747);
  assert.equal(ns.GeneratedRoute.rxp.version, '4.11.35');
});

test('zone names resolve to a uiMapId from the zone table comments; numbers, aliases and continents too', () => {
  const zones = zoneIds([
    '    [215] = 1412, -- Mulgore',
    '    [221] = 1412, -- Camp Narache -> Mulgore',
    '    [1519] = 1453, -- Stormwind City',
  ].join('\n'));
  assert.equal(zones.get('Mulgore'), 1412);
  assert.equal(zones.get('Camp Narache'), undefined, 'a subzone comment is not a zone name');
  const text = [
    '#name Zones', 'step', '    .goto Mulgore,44.92,77.12', 'step', '    .goto 2521,42.82,23.41', 'step', '    .goto StormwindClassic,50,50',
    'step', '    .goto Kalimdor,40,50', 'step', '    .goto Nowhere Land,10,10', 'step', '    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12',
  ].join('\n');
  const { guide, report } = compileGuideText(text, { variant: 'standard', zones });
  assert.deepEqual(guide.steps.map((s) => s.point.uiMapId), [1412, 2521, 1453, 1414, undefined, 1412]);
  assert.deepEqual(guide.steps[0].point, { zone: 'Mulgore', zx: 0.4492, zy: 0.7712, uiMapId: 1412, space: 'map' });
  assert.equal(guide.steps[5].point.space, 'world');
  assert.deepEqual({ zone: report.zone, world: report.world, unresolved: report.unresolved }, { zone: 5, world: 1, unresolved: 1 });
  assert.deepEqual(report.unresolvedZones, { 'Nowhere Land': 1 });
});

test('guard arguments keep their number before a comment or label, and a coordinate typo keeps its leading number', () => {
  const text = ['#name Guards', 'step', '    .isOnQuest 747 --The Hunt Begins', '    .maxlevel 11,BandarionKeepSkip', '    .goto 1411/1,-4214.45,-623.92.00'].join('\n');
  const { guide } = compileGuideText(text);
  assert.deepEqual(guide.steps[0].guards, [{ kind: 'isOnQuest', questId: 747 }, { kind: 'maxlevel', level: 11 }]);
  assert.equal(guide.steps[0].point.y, -623.92);
});

test('rendering refuses a value that is not a finite number, which Lua would read as nil', () => {
  assert.throws(() => renderRouteLua({ guides: [{ steps: [{ guards: [{ kind: 'maxlevel', level: NaN }] }] }], report: { version: 'v', hash: 'h' } }), /not a finite number/);
});
