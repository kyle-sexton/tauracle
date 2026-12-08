/**
 * Route accuracy audit: every compiled route step of each faction (addon/Tauracle_Route<Faction>/Route.lua) against the
 * quest data the game reads (Tauracle_Data's QuestSource with Generated/Plan.lua's overrides), as the arrow aims
 * (Features/Route/Service.lua Route:Aim): an accept or turn-in at its giver's spawns, preferring the NPC the step
 * names; an objective at its objective spots. A step whose quest the data lacks, whose quest the faction cannot take,
 * whose named NPC does not give or take the quest, or whose data spot is off the guide's own point is a misdirection.
 * Usage: node tools/route-audit.mjs [--faction Horde|Alliance] [--addons <addon dir>] [--out <dir>] [--json] [--aggregate]
 * --aggregate audits each faction's Aggregate.lua as well, with its accepts checked against the vetted store
 * (questChoice); its spot-offs are not settled by QuestieDB, the source its points come from.
 * Exits 1 when any step misdirects.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from './config.mjs';
import { globalAsJson, readGlobals } from './lua.mjs';
import { readForeverFacts } from './route.mjs';
import { loadAdapter, run, stubEngine } from './questie.mjs';

export const NPC_YARDS = 40;
export const OBJECTIVE_YARDS = 250;
const UNFIT_SCALE = 3000;

export const FACTION_RACES = { Alliance: 1 | 4 | 8 | 64, Horde: 2 | 16 | 32 | 128 };
const RACES = { Alliance: ['Human', 'Dwarf', 'NightElf', 'Gnome', 'Skyborne'], Horde: ['Orc', 'Scourge', 'Tauren', 'Troll', 'Skyborne'] };
const KNOWN_RACES = FACTION_RACES.Alliance | FACTION_RACES.Horde;

const AUDIT = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local route = __route
local factionRaces, knownRaces = __factionRaces, __knownRaces
local NPC_YARDS, OBJECTIVE_YARDS, UNFIT = __npcYards, __objectiveYards, __unfitScale

-- Each map's world yards from the guide points that give both (as tests/route-replay/replay.lua fits them).
local fit = {}
do
  local sums = {}
  for _, guide in ipairs(__fitGuides) do
    for _, step in ipairs(guide.steps) do
      local all = { step.point }
      for _, p in ipairs(step.points or {}) do all[#all + 1] = p end
      for _, p in ipairs(all) do
        if p and p.space == "world" and p.zx and p.zy and p.x and p.y and p.uiMapId then
          local m = sums[p.uiMapId] or { inst = p.instance, xs = {}, ys = {} }
          sums[p.uiMapId] = m
          m.xs[#m.xs + 1], m.ys[#m.ys + 1] = { p.zx, p.x }, { p.zy, p.y }
        end
      end
    end
  end
  local function line(points)
    local n, sx, sy, sxx, sxy = #points, 0, 0, 0, 0
    for _, q in ipairs(points) do sx, sy, sxx, sxy = sx + q[1], sy + q[2], sxx + q[1] * q[1], sxy + q[1] * q[2] end
    local d = n * sxx - sx * sx
    if math.abs(d) < 1e-9 then return nil end
    local slope = (n * sxy - sx * sy) / d
    return (sy - slope * sx) / n, slope
  end
  for uiMapId, m in pairs(sums) do
    local x0, xs = line(m.xs)
    local y0, ys = line(m.ys)
    if x0 and y0 and xs < 0 and ys < 0 then fit[uiMapId] = { x0 = x0, xs = xs, y0 = y0, ys = ys, inst = m.inst } end
  end
end

local function toWorld(uiMapId, x, y)
  local f = fit[uiMapId]
  if not f then return nil end
  return { x = f.x0 + f.xs * x, y = f.y0 + f.ys * y, inst = f.inst }
end

-- A guide point as { uiMapId, x, y (map units), world? }.
local function guidePoint(p)
  if not (p and p.uiMapId) then return nil end
  if p.space == "world" then
    local f = fit[p.uiMapId]
    local w = { x = p.x, y = p.y, inst = p.instance }
    if f then return { uiMapId = p.uiMapId, x = (p.x - f.x0) / f.xs, y = (p.y - f.y0) / f.ys, world = w } end
    if p.zx then return { uiMapId = p.uiMapId, x = p.zx, y = p.zy, world = w } end
    return { uiMapId = p.uiMapId, world = w }
  end
  if not p.zx then return nil end
  return { uiMapId = p.uiMapId, x = p.zx, y = p.zy, world = toWorld(p.uiMapId, p.zx, p.zy) }
end

-- Yards from guide point g to data point d: through world yards when both maps are fit, else map units on one map
-- (scaled); nil when they cannot be compared (different maps, one unfit).
local function yards(g, d)
  if d.x < 0 or d.y < 0 then return nil end
  local dw = toWorld(d.uiMapId, d.x, d.y)
  if g.world and dw then
    if g.world.inst ~= dw.inst then return nil end
    return math.sqrt((g.world.x - dw.x) ^ 2 + (g.world.y - dw.y) ^ 2)
  end
  if g.x and g.uiMapId == d.uiMapId then return math.sqrt((g.x - d.x) ^ 2 + (g.y - d.y) ^ 2) * UNFIT end
  return nil
end

local function nearest(gs, points)
  local best, at, maps = nil, nil, {}
  for _, d in ipairs(points) do
    maps[d.uiMapId] = true
    for _, g in ipairs(gs) do
      local y = yards(g, d)
      if y and (not best or y < best) then best, at = y, d end
    end
  end
  local list = {}
  for m in pairs(maps) do list[#list + 1] = m end
  table.sort(list)
  return best, at, list
end

local pairsOut = {}
local out, stats = {}, { steps = 0, elements = 0, byKind = {} }
local function flag(kind, row)
  row.kind = kind
  out[#out + 1] = row
  stats.byKind[kind] = (stats.byKind[kind] or 0) + 1
end

-- As Route:Aim: a collect of an item that is no objective of its quest aims at the guide's own point.
local function objectiveItem(e, q)
  if not e.item then return true end
  for _, o in ipairs(q.objectives or {}) do if o.kind == "item" and o.id == e.item then return true end end
  return false
end

local cache = {}
local function quest(id)
  if cache[id] == nil then cache[id] = s:Quest(id) or false end
  return cache[id] or nil
end
local npcCache = {}
local function npc(id)
  if npcCache[id] == nil then npcCache[id] = s:Npc(id) or false end
  return npcCache[id] or nil
end

local function round(v) return v and math.floor(v + 0.5) or nil end

-- The characters of the faction a guide and step are for (Port.Chain's guide pick, then the step's filter), at the cap.
local Filter = __tauracle.RouteFilter
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local chars = {}
for _, race in ipairs(__races) do
  for _, class in ipairs(CLASSES) do chars[#chars + 1] = { race = race, class = class, faction = __faction, level = 60, game = "CLASSIC", locale = "enUS" } end
end
local function whoFor(guide, step)
  local n = 0
  for _, c in ipairs(chars) do
    if (guide.faction == nil or guide.faction == c.faction) and Filter.Applies(guide.filter, c) and Filter.Applies(step.filter, c) then n = n + 1 end
  end
  return n
end
local function sameName(a, b)
  if not (a and b) then return false end
  a, b = string.lower(a), string.lower(b)
  return a == b or string.sub(a, 1, #b + 1) == b .. " " or string.sub(b, 1, #a + 1) == a .. " "
end

for gi, guide in ipairs(route.guides) do
  for si, step in ipairs(guide.steps) do
    local who = whoFor(guide, step)
    if who > 0 then
    stats.steps = stats.steps + 1
    local where = { guide = guide.name or guide.variant, group = guide.group, gi = gi, step = si, text = step.text, filter = step.filter }
    local target
    local targets = {}
    for _, e in ipairs(step.elements) do
      if e.kind == "target" then
        target = target or e.name
        targets[#targets + 1] = e.name
      end
    end
    local function targeted(name)
      for _, t in ipairs(targets) do if sameName(name, t) then return true end end
      return false
    end
    local gs = {}
    local main = guidePoint(step.point)
    if main then gs[1] = main end
    for _, p in ipairs(step.points or {}) do
      local g = guidePoint(p)
      if g then gs[#gs + 1] = g end
    end
    for _, e in ipairs(step.elements) do
      if e.questId and (e.kind == "accept" or e.kind == "turnin" or e.kind == "complete") then
        stats.elements = stats.elements + 1
        local base = { guide = where.guide, group = where.group, gi = gi, step = si, text = where.text, filter = where.filter,
          who = who, element = e.kind, questId = e.questId, objective = e.objective, target = target,
          guideMap = main and main.uiMapId, guideX = main and main.x, guideY = main and main.y }
        local q = quest(e.questId)
        if not q then
          flag("quest-missing", base)
        else
          base.questName = q.name
          local races = q.races or 0
          if races ~= 0 and (races & knownRaces) == races and (races & factionRaces) == 0 then
            base.races = races
            flag("quest-other-faction", base)
          end
          if e.kind == "accept" or e.kind == "turnin" then
            local ids = (e.kind == "accept" and q.starters or q.finishers) or {}
            local points, named, names = {}, {}, {}
            for _, id in ipairs(ids) do
              local n = npc(id)
              if n then
                names[#names + 1] = n.name
                if targeted(n.name) then named[#named + 1] = n end
              end
            end
            local use = #named > 0 and named or {}
            if #use == 0 then for _, id in ipairs(ids) do use[#use + 1] = npc(id) end end
            for _, n in ipairs(use) do
              for _, p in ipairs(n.points or {}) do points[#points + 1] = p end
              for _, path in ipairs(n.paths or {}) do
                for _, xy in ipairs(path.points or {}) do points[#points + 1] = { uiMapId = path.uiMapId, x = xy[1], y = xy[2] } end
              end
            end
            if #ids == 0 then for _, p in ipairs((e.kind == "accept" and q.starts or q.ends) or {}) do points[#points + 1] = p end end
            base.dataNpcs = names
            base.npcIds = {}
            for _, n in ipairs(use) do base.npcIds[#base.npcIds + 1] = n.id end
            if target and #ids > 0 and #named == 0 then flag("npc-not-giver", base) end
            if #points == 0 then
              if #ids > 0 or (e.kind == "accept" and not q.startItem) then flag("no-data-spot", base) end
            elseif #gs > 0 then
              local d, at, maps = nearest(gs, points)
              base.dataMaps = maps
              if at and main and main.x and at.uiMapId == main.uiMapId then
                pairsOut[#pairsOut + 1] = { map = at.uiMapId, gx = main.x, gy = main.y, dx = at.x, dy = at.y, yards = d, q = e.questId, npc = names[1] }
              end
              if not d then
                local on = false
                for _, m in ipairs(maps) do on = on or m == base.guideMap end
                if not on then flag((fit[base.guideMap] and fit[maps[1]]) and "zone-mismatch" or "zone-unverified", base) end
              elseif d > NPC_YARDS then
                base.yards, base.dataX, base.dataY, base.dataMap = round(d), at.x, at.y, at.uiMapId
                flag("spot-off", base)
              end
            end
          elseif #gs > 0 and not target and objectiveItem(e, q) then
            local points = {}
            for i, o in ipairs(q.objectives or {}) do
              if (e.item and o.kind == "item" and o.id == e.item) or (not e.item and (not e.objective or e.objective == i)) then
                for _, p in ipairs(o.points or {}) do points[#points + 1] = p end
                for _, m in ipairs(o.mobs or {}) do for _, p in ipairs(m.points or {}) do points[#points + 1] = p end end
                for _, ob in ipairs(o.objects or {}) do for _, p in ipairs(ob.points or {}) do points[#points + 1] = p end end
              end
            end
            for _, o in ipairs(q.extraObjectives or {}) do
              if not e.item and (not e.objective or e.objective == o.index) then for _, p in ipairs(o.points or {}) do points[#points + 1] = p end end
            end
            if #points > 0 then
              local d, at, maps = nearest(gs, points)
              base.dataMaps = maps
              if not d then
                local on = false
                for _, m in ipairs(maps) do on = on or m == base.guideMap end
                if not on then flag("objective-zone-mismatch", base) end
              elseif d > OBJECTIVE_YARDS then
                base.yards, base.dataX, base.dataY, base.dataMap = round(d), at.x, at.y, at.uiMapId
                flag("objective-off", base)
              end
            end
          end
        end
      end
    end
  end
end
    end
__audit = { findings = out, stats = stats, pairs = pairsOut }
`;

/** NPC id -> its points in QuestieDB's dump (tools/questie.mjs), map units 0..1. */
export function questieNpcs(dir) {
  const out = new Map();
  if (!existsSync(dir)) return out;
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    for (const n of JSON.parse(readFileSync(join(dir, f), 'utf8')).npcs ?? []) {
      const had = out.get(n.id) ?? out.set(n.id, []).get(n.id);
      had.push(...(n.points ?? []));
    }
  }
  return out;
}

/**
 * A spot-off settled by a third source, QuestieDB's spawns, as a 2-of-3 majority with the guide and Tauracle_Data:
 * "data" when QuestieDB sides with the guide (the arrow, on Tauracle_Data, is wrong), "guide" when it sides with
 * Tauracle_Data (the arrow is right; the guide's own point is off), else "split" (an in-game check settles it).
 */
export function majority(finding, questie, limit = NPC_YARDS) {
  const { guideMap: m, guideX: gx, guideY: gy, dataX: dx, dataY: dy, yards } = finding;
  const span = Math.hypot(gx - dx, gy - dy);
  if (!(span > 0 && yards)) return 'split';
  const perUnit = yards / span;
  const near = (x, y) => (finding.npcIds ?? []).some((id) => (questie.get(id) ?? []).some((p) => p.uiMapId === m && Math.hypot(p.x - x, p.y - y) * perUnit <= limit));
  const withGuide = near(gx, gy), withData = near(dx, dy);
  if (withGuide && !withData) return 'data';
  if (withData && !withGuide) return 'guide';
  return 'split';
}

/**
 * The accepts of `guides` whose quest the vetted store (readForeverFacts) puts outside the faction's leveling route:
 * "quest-event" (a world event), "quest-unwitnessed" (only QuestieDB or the client's db2 know it) and
 * "quest-faction-store" (the store's winning faction is the other one).
 */
export function questChoice(guides, faction, facts) {
  const letter = faction === 'Horde' ? 'H' : 'A';
  const out = [];
  guides.forEach((guide, gi) => guide.steps.forEach((step, si) => {
    for (const e of step.elements) {
      if (e.kind !== 'accept' || !e.questId) continue;
      const f = facts.quests.get(e.questId) ?? {};
      const kind = f.seasonal ? 'quest-event' : f.absent ? 'quest-unwitnessed'
        : ['A', 'H'].includes(f.faction) && f.faction !== letter ? 'quest-faction-store' : null;
      if (kind) out.push({ kind, guide: guide.name ?? guide.variant, gi: gi + 1, step: si + 1, element: 'accept', questId: e.questId, storeFaction: f.faction });
    }
  }));
  return out;
}

/** The faction's aggregate guides from Tauracle_Route<Faction>/Aggregate.lua under `addons`. */
export async function aggregateGuides(faction, addons = addonRoot) {
  const src = readFileSync(join(addons, `Tauracle_Route${faction}`, 'Aggregate.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}
assert(load([==[${src}]==]))("Tauracle_Route${faction}", ns)`, ['ns']);
  return ns.GeneratedAggregate.factions[faction] ?? [];
}

/**
 * { findings, stats } for one faction, from the route, Tauracle_Data and Plan.lua under `addons`; `aggregate` audits
 * the faction's Aggregate.lua instead of its Route.lua.
 */
export async function auditFaction(faction, { addons = addonRoot, aggregate = false } = {}) {
  const routeFile = (f) => join(addons, `Tauracle_Route${f}`, 'Route.lua');
  const aggregateFile = join(addons, `Tauracle_Route${faction}`, 'Aggregate.lua');
  const dataAddon = join(addons, 'Tauracle_Data');
  const plan = join(addons, 'Tauracle', 'Generated', 'Plan.lua');
  for (const f of [routeFile(faction), join(dataAddon, 'Quests.lua'), plan, ...(aggregate ? [aggregateFile] : [])]) {
    if (!existsSync(f)) throw new Error(`missing ${f} (node tools/route.mjs [--aggregate], tools/data.mjs, tools/plan.mjs)`);
  }
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, { plan, dataAddon });
    await run(lua, join(dataAddon, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(lua, join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'), 'Tauracle/Sources/TauracleData/Quests.lua', '"Tauracle"', '__tauracle');
    await lua.doString('__fitGuides = {}');
    for (const f of ['Horde', 'Alliance']) {
      await lua.doString(`__scratch = {}`);
      if (!existsSync(routeFile(f))) continue;
      await run(lua, routeFile(f), `Tauracle_Route${f}/Route.lua`, `"Tauracle_Route${f}"`, '__scratch');
      await lua.doString(`for _, g in ipairs(__scratch.GeneratedRoute.guides) do __fitGuides[#__fitGuides + 1] = g end${f === faction ? '; __route = __scratch.GeneratedRoute' : ''}`);
    }
    if (aggregate) {
      await lua.doString('__scratch = {}');
      await run(lua, aggregateFile, `Tauracle_Route${faction}/Aggregate.lua`, `"Tauracle_Route${faction}"`, '__scratch');
      await lua.doString(`__route = { guides = __scratch.GeneratedAggregate.factions[${JSON.stringify(faction)}] or {} }`);
    }
    await run(lua, join(addonRoot, 'Tauracle', 'Features', 'Route', 'Filter.lua'), 'Tauracle/Features/Route/Filter.lua', '"Tauracle"', '__tauracle');
    await lua.doString(`__races = {${RACES[faction].map((r) => JSON.stringify(r)).join(',')}}; __faction = ${JSON.stringify(faction)}`);
    lua.global.set('__factionRaces', FACTION_RACES[faction]);
    lua.global.set('__knownRaces', KNOWN_RACES);
    lua.global.set('__npcYards', NPC_YARDS);
    lua.global.set('__objectiveYards', OBJECTIVE_YARDS);
    lua.global.set('__unfitScale', UNFIT_SCALE);
    await lua.doString(AUDIT);
    return await globalAsJson(lua, '__audit');
  } finally {
    lua.global.close();
  }
}

async function main() {
  const { values } = parseArgs({ options: { faction: { type: 'string' }, addons: { type: 'string' }, out: { type: 'string' }, json: { type: 'boolean' }, aggregate: { type: 'boolean' }, store: { type: 'string' } } });
  const factions = values.faction ? [values.faction] : ['Alliance', 'Horde'];
  const outDir = values.out ?? join(repoRoot, '.work', 'route-audit');
  mkdirSync(outDir, { recursive: true });
  let total = 0;
  const facts = values.aggregate ? await readForeverFacts(values.store ?? join(repoRoot, 'data', 'forever', 'store')) : null;
  const runs = factions.flatMap((faction) => [{ faction, name: faction }, ...(values.aggregate ? [{ faction, name: `${faction}.aggregate`, aggregate: true }] : [])]);
  for (const { faction, name, aggregate } of runs) {
    const { findings, stats, pairs } = await auditFaction(faction, { addons: values.addons ?? addonRoot, aggregate });
    const questie = questieNpcs(join(repoRoot, 'data', 'quests', faction));
    const all = (Array.isArray(findings) ? findings : []).map((r) => (aggregate ? { ...r, source: 'aggregate' } : r));
    if (aggregate) all.push(...questChoice(await aggregateGuides(faction, values.addons ?? addonRoot), faction, facts).map((r) => ({ ...r, source: 'aggregate' })));
    const settled = all.map((r) => (r.kind === 'spot-off' && !aggregate ? { ...r, wrong: majority(r, questie) } : r));
    const list = settled.filter((r) => r.wrong !== 'guide');
    stats.guideOnly = settled.length - list.length;
    stats.byKind = {};
    for (const r of list) {
      const k = r.wrong ? `${r.kind}:${r.wrong}` : r.kind;
      stats.byKind[k] = (stats.byKind[k] ?? 0) + 1;
    }
    total += list.length;
    writeFileSync(join(outDir, `${name}.json`), JSON.stringify(list, null, 1));
    writeFileSync(join(outDir, `${name}.pairs.json`), JSON.stringify(pairs ?? []));
    if (values.json) continue;
    console.log(`${name}: steps=${stats.steps} quest elements=${stats.elements} misdirecting=${list.length} ${JSON.stringify(stats.byKind ?? {})} guide-only=${stats.guideOnly} -> ${join(outDir, `${name}.json`)}`);
  }
  process.exitCode = total ? 1 : 0;
}

if (process.argv[1]?.endsWith('route-audit.mjs')) await main();
