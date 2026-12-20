import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const at = (...p) => join(root, ...p);
const routeFile = (faction) => at(`addon/Tauracle_Route${faction}/Route.lua`);
const DATA = ['Begin.lua', 'Zones.lua', 'Quests.lua', 'End.lua'].map(
  (f) => `addon/Tauracle_Data/${f}`,
);
const FILES = [
  'Core/Boot.lua',
  'Core/Facade.lua',
  'Core/ClientApi/Base.lua',
  'Core/ClientApi/Map.lua',
  'Core/ClientApi/Quests.lua',
  'Core/ClientApi/Frames.lua',
  'Core/Events.lua',
  'Core/CombatQueue.lua',
  'Kernel/Provenance.lua',
  'Kernel/Journal.lua',
  'Kernel/Plan.lua',
  'Kernel/Settings.lua',
  'Kernel/Features.lua',
  'Adapters/Settings/Memory.lua',
  'Features/Quests/Options.lua',
  'Features/Route/Options.lua',
  'Kernel/SourceRegistry.lua',
  'Display/MapPins.lua',
  'Display/RouteLine.lua',
  'Display/Arrow.lua',
  'Sources/Quests/Port.lua',
  'Sources/TauracleData/Adapter.lua',
  'Sources/TauracleData/Quests.lua',
  'Features/Quests/Spots.lua',
  'Features/Quests/Rules.lua',
  'Features/Route/Filter.lua',
  'Features/Route/Port.lua',
  'Features/Route/Guide.lua',
  'Features/Route/Service.lua',
].map((f) => `addon/Tauracle/${f}`);
const skip = (faction) => {
  const missing = [routeFile(faction), ...DATA.map((f) => at(f))].filter((f) => !existsSync(f));
  return missing.length
    ? `missing ${missing.join(', ')} (node tools/route.mjs, node tools/data.mjs)`
    : false;
};

const SETUP = String.raw`
local ns = __addon_ns
local api = ns.ClientApi
local c = __case
local function fake()
  local object = { shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake() end
  object.CreateTexture = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
api.CreateFrame = function() return fake() end
api.Global = function(name) return name == "TauracleData" and TauracleData or fake() end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
local QuestSource = ns.SourceAdapters.TauracleData.provides.QuestSource
ns.Sources = {
  Ask = function(_, port, method, ...)
    if port == "QuestSource" and QuestSource[method] then
      local value = QuestSource[method](QuestSource, ...)
      return value ~= nil and { value = value } or nil
    end
    if port == "SpotSource" then return { value = {} } end
    return nil
  end,
  Answers = function() return {} end,
}
local W, H = 10000, 10000
api.MapToWorld = function(uiMapId, x, y) if uiMapId == c.stand.uiMapId then return W * x, H * y, 0 end end
api.MapPosFromWorld = function(_, x, y) return x / W, y / H end
api.PlayerWorldPosition = function() return W * c.stand.x, H * c.stand.y, 0 end
api.PlayerMapId = function() return c.stand.uiMapId end
api.MapZone = function(id) return id end
api.MapName = function() return "" end
api.PlayerClass, api.PlayerRaceFile, api.PlayerFaction = function() return c.class end, function() return c.race end, function() return c.faction end
api.PlayerGender, api.Locale, api.PlayerLevel = function() return "MALE" end, function() return "enUS" end, function() return c.level end
api.PlayerXP = function() return 0, 1000 end
api.ItemCount = function(item) return (c.items or {})[tostring(item)] or 0 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function(q) return q == c.quest end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function(q, i) for _, o in ipairs(c.done or {}) do if o == i then return true end end return false end
api.QuestObjectiveProgress = function() return false, 0, 1 end
api.QuestObjectives = function(q)
  local out = {}
  if q ~= c.quest then return out end
  for _, i in ipairs(c.done or {}) do out[i] = { finished = true } end
  return out
end
api.Now = function() return 1 end
api.QuestGreenRange = function() return 5 end
api.HostileTarget = function() return false end
TauracleCharacter = { mode = "fast" }
ns.Journal:Init()

local Port, route = ns.RoutePort, ns.Facade.Route
local ctx = { class = c.class, race = c.race, faction = c.faction, level = c.level, game = "FOREVER", gender = 2, variant = "standard" }
local steps = Port.Chain(__route.guides, ctx)
local step = steps[assert(Port.Find(steps, c.step), c.step)]
local info = QuestSource:Quest(c.quest)
local sources = {}
for _, o in ipairs(info.objectives or {}) do
  local list = {}
  local src = o.kind == "item" and ns.QuestRules.ItemSource(o, function(id) return QuestSource:Npc(id) end)
  local rows = src and ((src.kind == "object" and src.objects) or (src.kind == "npc" and src.npcs))
  for _, row in ipairs(rows or { o }) do for _, p in ipairs(row.points or {}) do list[#list + 1] = p end end
  sources[#sources + 1] = { kind = o.kind, id = o.id, name = o.name, points = list }
end
local aim = route:Aim(step, ctx)
local kills = {}
for i, k in ipairs(route:Kills(step, ctx)) do kills[i] = k.name end
__result = { elements = step.elements, sources = sources, kills = kills,
  aim = aim and { x = aim.point and aim.point.x, y = aim.point and aim.point.y, uiMapId = aim.point and aim.point.uiMapId, mode = aim.mode } }
`;

async function serve(c) {
  const lua = await createEngine();
  try {
    await lua.doString('__addon_ns = {}');
    for (const file of [...DATA, ...FILES]) {
      lua.global.set('__src', readFileSync(at(file), 'utf8'));
      await lua.doString(
        `assert(load(__src, ${JSON.stringify(`@${file}`)}))("Tauracle", __addon_ns)`,
      );
    }
    lua.global.set('__src', readFileSync(routeFile(c.faction), 'utf8'));
    await lua.doString(
      'local s = {}; assert(load(__src, "@Route.lua"))("Tauracle_Route", s); __route = s.GeneratedRoute; __src = nil',
    );
    await lua.doString(`__case = ${toLua(c)}`);
    await lua.doString(SETUP);
    return await globalAsJson(lua, '__result');
  } finally {
    lua.global.close();
  }
}

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

const near = (a, b) =>
  a.uiMapId === b.uiMapId && Math.abs(a.x - b.x) < 0.001 && Math.abs(a.y - b.y) < 0.001;
const sourceOf = (r, p) =>
  r.sources.filter((s) => s.points.some((q) => near(p, q))).map((s) => s.name);
const DWARF = { faction: 'Alliance', race: 'Dwarf', class: 'WARRIOR', level: 12 };

test(
  'a .collect of Bear Meat aims at the bears and lists only them, though the player stands among the spiders',
  skipIf(skip('Alliance')),
  async () => {
    const spider = { uiMapId: 1432, x: 0.462, y: 0.73 };
    const r = await serve({
      ...DWARF,
      quest: 418,
      done: [1],
      items: { 3172: 3, 3174: 3 },
      step: '12-14 Loch Modan (Dwarf/Gnome)#47',
      stand: spider,
    });
    assert.deepEqual(sourceOf(r, spider), ['Spider Ichor']);
    assert.ok(r.aim, 'no aim');
    assert.deepEqual(sourceOf(r, r.aim), ['Bear Meat'], JSON.stringify(r.aim));
    assert.ok(r.kills.includes('Elder Black Bear'), JSON.stringify(r.kills));
    assert.deepEqual(
      r.kills.filter((k) => /Spider|Tarantula|Recluse/.test(k)),
      [],
    );
  },
);

test(
  "a vendor .collect tied to a quest lists none of the quest's mobs: 1-6 Durotar#93 names no Kul Tiras mob",
  skipIf(skip('Horde')),
  async () => {
    const r = await serve({
      faction: 'Horde',
      race: 'Orc',
      class: 'WARRIOR',
      level: 4,
      quest: 784,
      step: '1-6 Durotar#93',
      stand: { uiMapId: 1411, x: 0.5, y: 0.5 },
    });
    assert.deepEqual(
      r.elements.filter((e) => e.kind === 'complete').map((e) => [e.questId, e.item]),
      [[784, 2901]],
    );
    assert.ok(
      r.sources.some((s) => /Kul Tiras/.test(s.name)),
      JSON.stringify(r.sources.map((s) => s.name)),
    );
    assert.deepEqual(r.kills, []);
  },
);
