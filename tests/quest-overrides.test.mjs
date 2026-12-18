// The aggregated quest data (data/overrides/quests.json, tools/consensus.mjs) compiled into Generated/Plan.lua by
// tools/plan.mjs: winner values only, grouped by field kind, and read by the QuestieDB port in the game.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { compileQuestOverrides, renderPlanLua, writePlan } from '../tools/plan.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { runSpec } from '../tools/lua-spec.mjs';

const fixture = JSON.parse(readFileSync(join(import.meta.dirname, 'fixtures', 'consensus', 'overrides-quest-30.json'), 'utf8')).overrides;

const cite = { source: 'wowhead', url: 'https://www.wowhead.com/forever/quest=9', checkedAt: '2026-12-04T00:00:00.000Z', others: { questie: [] } };
const objective = { kind: 'item', id: 500, name: 'Shiny Thing', count: 2 };
const point = { uiMapId: 1421, x: 0.296, y: 0.294 };
const ender = { kind: 'npc', id: 77, name: 'Bob', points: [point] };

// One row per field kind: the override as consensus writes it, the compiled group it lands in, and its value there.
const KINDS = [
  { field: 'objectives', value: [objective], group: 'objectives', key: null, want: [objective] },
  { field: 'location:item:500', value: [point], group: 'location', key: 'item:500', want: [point] },
  { field: 'itemSource:500', value: [{ kind: 'object', id: 177844, name: 'Strange Lockbox' }], group: 'itemSource', key: '500', want: [{ kind: 'object', id: 177844, name: 'Strange Lockbox' }] },
  { field: 'start', value: ender, group: 'start', key: null, want: ender },
  { field: 'start', value: { kind: 'item', id: 1307, name: 'Gold Pickup Schedule', from: [{ kind: 'npc', id: 97, name: 'Riverpaw Runt' }], points: [point] },
    group: 'start', key: null, want: { kind: 'item', id: 1307, name: 'Gold Pickup Schedule', from: [{ kind: 'npc', id: 97, name: 'Riverpaw Runt' }], points: [point] } },
  { field: 'end', value: { kind: 'object', id: 88, name: 'Box', points: [] }, group: 'end', key: null, want: { kind: 'object', id: 88, name: 'Box', points: [] } },
];

for (const row of KINDS) {
  test(`a ${row.group} override compiles to its winner value alone, under ${row.group}`, () => {
    const { quests, counts } = compileQuestOverrides({ 9: { [row.field]: { value: row.value, ...cite } } });
    const got = row.key === null ? quests[9][row.group] : quests[9][row.group][row.key];
    assert.deepEqual(got, row.want);
    assert.equal(counts[row.group], 1);
    assert.deepEqual(Object.keys(quests[9]), [row.group]);
  });
}

test('a quest with no overrides compiles to nothing, and every kind counts 0', () => {
  const { quests, counts } = compileQuestOverrides({});
  assert.deepEqual(quests, {});
  assert.deepEqual(counts, { objectives: 0, location: 0, itemSource: 0, start: 0, end: 0 });
});

test('an override field of no known kind fails the compile instead of being dropped', () => {
  assert.throws(() => compileQuestOverrides({ 9: { prereqs: { value: [1], ...cite } } }), /unknown override field: quest 9 prereqs/);
});

test('an unresolved field compiles to nothing while a settled field of the same quest compiles', () => {
  const { quests, counts } = compileQuestOverrides({ 9: {
    end: { unresolved: true, candidates: { questie: { kind: null, id: null, points: [point] }, foreverdb: ender } },
    start: { value: ender, ...cite },
  } });
  assert.deepEqual(quests, { 9: { start: { kind: 'npc', id: 77, name: 'Bob', points: [point] } } });
  assert.deepEqual(counts, { objectives: 0, location: 0, itemSource: 0, start: 1, end: 0 });
});

test('quest 30 compiles to the two pendant halves and the pendant, the Silverpine lockbox spot and the lockbox sources', () => {
  const { quests, counts } = compileQuestOverrides(fixture);
  assert.deepEqual(quests[30].objectives.map((o) => [o.id, o.count]), [[15882, 1], [15883, 1], [15885, 1]]);
  assert.deepEqual(quests[30].location['item:15882'][0], { uiMapId: 1421, x: 0.296, y: 0.294 });
  assert.deepEqual(quests[30].itemSource[15882].map((s) => s.id), [177790, 177844]);
  assert.deepEqual(counts, { objectives: 1, location: 2, itemSource: 2, start: 0, end: 0 });
});

test('the compiled Lua carries no source, url, file, checkedAt or others, and no web address', () => {
  const lua = renderPlanLua([], { quests: compileQuestOverrides(fixture).quests });
  assert.ok(lua.includes('ns.GeneratedQuests'), 'the quests table is in the file');
  for (const word of ['source', 'url', 'file', 'checkedAt', 'others', 'wowhead', 'http']) {
    assert.equal(new RegExp(`\\b${word}\\b`).test(lua), false, `no "${word}" in the compiled Lua`);
  }
});

test('the compiled Lua loads in Lua with numeric quest and item ids and an `end` key', async () => {
  const quests = compileQuestOverrides({ ...fixture, 9: { end: { value: ender, ...cite } } }).quests;
  const lua = renderPlanLua([], { quests });
  const { got } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)\nlocal q = ns.GeneratedQuests
got = { q[30].itemSource[15883][1].id, q[30].location["item:15882"][1].uiMapId, q[30].objectives[1].name, q[9]["end"].id }`, ['got']);
  assert.deepEqual(got, [177792, 1421, 'Half Pendant of Aquatic Endurance', 77]);
});

test('without overrides the plan file has no quests table', () => {
  assert.equal(renderPlanLua([]).includes('GeneratedQuests'), false);
});

// The addon files the quest 30 run loads, in Tauracle.toc order, then the compiled Plan.lua.
const ADDON_FILES = ['Core/Boot.lua', 'Core/Facade.lua', 'Core/ClientApi/Base.lua', 'Core/ClientApi/Map.lua', 'Core/ClientApi/Quests.lua',
  'Core/ClientApi/Frames.lua', 'Core/Events.lua', 'Core/CombatQueue.lua', 'Kernel/Provenance.lua', 'Kernel/Journal.lua', 'Kernel/Plan.lua',
  'Kernel/Settings.lua', 'Kernel/Features.lua', 'Kernel/SourceRegistry.lua', 'Adapters/Settings/Memory.lua', 'Display/MapPins.lua',
  'Sources/Quests/Port.lua', 'Sources/QuestieDB/Adapter.lua', 'Sources/TauracleData/Adapter.lua', 'Features/Quests/Options.lua', 'Features/Quests/Rules.lua', 'Features/Quests/Objectives.lua'];
const luaString = (s) => `[==[${s}]==]`;
const load = (name, chunk) => `assert(load(${luaString(chunk)}, ${luaString(`@${name}`)}))("Tauracle", __addon_ns)`;

// Quest 30 as QuestieDB holds it (tests/fixtures/consensus/questie-quests.json): one objective, the pendant (item
// 15885), found in Moonglade 36,41; its giver and finisher made up. Area ids as QuestieDB's zone table maps them.
const QUEST_30 = String.raw`
local ns = __addon_ns
local function entity(rows)
  return { Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end }
end
TauracleQuestieDB = {
  Quest = entity({ [2] = { name = "Sharptalon's Claw" }, [30] = { name = "Trial of the Sea Lion", questLevel = 16, startedBy = { { 9001 } }, finishedBy = { { 9002 } },
    objectives = { nil, nil, { { 15885 } } } } }),
  Npc = entity({ [9001] = { name = "Giver", spawns = { [493] = { { 36.52, 40.1 } } } }, [9002] = { name = "Taker", spawns = { [493] = { { 56.21, 30.64 } } } } }),
  Object = entity({ [9100] = { name = "Shrine", spawns = { [493] = { { 36, 41.42 } } } } }),
  Item = entity({ [15885] = { name = "Pendant of the Sea Lion", objectDrops = { 9100 } } }),
}
TauracleData = { zones = { [130] = { 1421 }, [148] = { 1439 }, [17] = { 1413 }, [493] = { 1450 } } }
local api = ns.ClientApi
api.Global = function(name) return _G[name] end
api.QuestObjectiveDone = function() return false end
api.Now = function() return 1000 end
api.PlayerClassId = function() return 11 end
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.QuestieDB)
registry:Load()
ns.Sources = registry
ns.Facade.Quests = { InLog = function() return { registry:Ask("QuestSource", "Quest", 30) } end }
`;

const CHECKS_30 = String.raw`
local O = __addon_ns.QuestObjectives
-- A tooltip line without the kind icon before it.
local function said(pin) return (string.gsub(pin.lines[2][1], "^|T.-|t ", "")) end
local function openTexts()
  local texts = {}
  for i, open in ipairs(O:Open()) do texts[i] = __addon_ns.QuestObjectives.Text(open.objective) end
  return texts
end
describe("quest 30 through the port", function()
  it("lists the two pendant halves and the pendant, as the pins and the step say them", function()
    expect(openTexts()).to_equal({ "Collect Half Pendant of Aquatic Endurance", "Collect Half Pendant of Aquatic Agility", "Collect Pendant of the Sea Lion" })
  end)
  it("pins the Endurance half at the Silverpine lockbox, 29.6,29.4", function()
    local pins = O:PinsFor(1421)
    expect(#pins).to_equal(1)
    expect({ string.format("%.1f", pins[1].point.x * 100), pins[1].point.y * 100 >= 29.4 and pins[1].point.y * 100 <= 29.5 }).to_equal({ "29.6", true })
    expect(said(pins[1])).to_equal("Collect Half Pendant of Aquatic Endurance (2 spawns)")
  end)
  it("says the Endurance half is on a Strange Lockbox", function()
    expect(__addon_ns.QuestObjectives.Where(O:Open()[1].objective)).to_equal({ text = "on Strange Lockbox", brief = "on Strange Lockbox" })
  end)
  it("keeps QuestieDB's Moonglade spot for the pendant alone, no half pinned there", function()
    local pins = O:PinsFor(1450)
    expect({ #pins, said(pins[1]) }).to_equal({ 1, "Collect Pendant of the Sea Lion" })
  end)
end)
`;

test('quest 30 end to end: compiled Lua, then the port, then the objective list and pins', async () => {
  const compiled = renderPlanLua([], { quests: compileQuestOverrides(fixture).quests });
  const addon = join(import.meta.dirname, '..', 'addon', 'Tauracle');
  const setup = ['__addon_ns = {}', load('Generated/Plan.lua', compiled),
    ...ADDON_FILES.map((f) => load(f, readFileSync(join(addon, f), 'utf8'))), QUEST_30].join('\n');
  const results = await runSpec(CHECKS_30, setup);
  assert.equal(results.length, 4);
  for (const r of results) assert.ok(r.ok, `${r.name}: ${r.message}`);
});

test('writePlan puts the overrides file\'s quests into Plan.lua and counts them; a missing file gives none', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'p28c-plan-'));
  try {
    const overridesPath = join(dir, 'quests.json');
    writeFileSync(overridesPath, JSON.stringify(fixture));
    const dest = join(dir, 'Plan.lua');
    const written = await writePlan({ dest, overridesPath });
    assert.deepEqual(written.quests, { count: 1, counts: { objectives: 1, location: 2, itemSource: 2, start: 0, end: 0 } });
    const source = readFileSync(dest, 'utf8').replace(/^local _, ns = \.\.\.$/m, 'ns = {}');
    const { ids } = await readGlobals(`${source}\nids = {}\nfor i, o in ipairs(ns.GeneratedQuests[30].objectives) do ids[i] = o.id end`, ['ids']);
    assert.deepEqual(ids, [15882, 15883, 15885]);
    const none = await writePlan({ dest: join(dir, 'Bare.lua'), overridesPath: join(dir, 'missing.json') });
    assert.deepEqual(none.quests, { count: 0, counts: { objectives: 0, location: 0, itemSource: 0, start: 0, end: 0 } });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
