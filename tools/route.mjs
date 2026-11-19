// Compiles RestedXP's Forever guides (plain step text in RXPGuides/Guides) into Tauracle's route data,
// addon/Tauracle/Generated/Route.lua. RXPGuides' own code never loads; only its guide text is read.
// Usage: node tools/route.mjs        (reads the installed RXPGuides, writes Generated/Route.lua)
//        node tools/route.mjs --aggregate [--data data/quests] [--out Generated/Aggregate.lua]
//          (QuestieDB quests from /taur dump quests all, via tools/snapshot.mjs --all, per faction and level band)
// Compile settings are fixed per variant: standard = softcore, no season, auction house, normal XP rate;
// survival (Guides/SurvivalGuide) = hardcore. Every directive is either used, counted as ignored, or
// counted as unknown; the CLI fails on any unknown directive.
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, loadConfig, repoRoot } from './config.mjs';
import { readGlobals } from './lua.mjs';

const QUEST = new Set(['accept', 'turnin', 'complete']);
const GUARD = new Set(['isOnQuest', 'isNotOnQuest', 'isQuestComplete', 'isQuestNotComplete', 'isQuestTurnedIn', 'isQuestAvailable']);
// Directives that ask the player to do something by hand: shown as text only, never acted on.
const TEXT = new Set(['train', 'trainer', 'vendor', 'fly', 'fp', 'abandon', 'hs', 'home', 'bindlocation', 'use', 'usespell', 'cast', 'equip', 'destroy']);
const IGNORED = new Set(['target', 'mob', 'itemStat', 'itemcount', 'money', 'zoneskip', 'subzoneskip', 'group', 'skill', 'dungeon',
  'waypoint', 'zone', 'unitscan', 'skipgossipid', 'subzone', 'link', 'cooldown', 'disablecheckbox', 'deathskip', 'pin', 'line', 'timer',
  'aura', 'macro', 'solo', 'skipgossip', 'bankdeposit', 'bronzetube', 'showwhiledead', 'gossipoption', 'addquestitem', 'bankwithdraw',
  'clicknext', 'engrave']);

/** Plain text from a guide line: colour codes, textures and links removed. */
const clean = (s) => s.replace(/\|T[^|]*\|t/g, '').replace(/\|cRXP_[A-Z]+_|\|c[0-9a-fA-F]{8}|\|r/g, '').replace(/\s+/g, ' ').trim();

function splitFilter(line) {
  const i = line.lastIndexOf(' << ');
  return i < 0 ? [line, undefined] : [line.slice(0, i), line.slice(i + 4).trim()];
}

const pct = (s) => Math.round(Number(s) * 100) / 10000;
/** The leading number of a directive argument, before any comma, label or `--` comment. */
const leadingNumber = (arg) => Number(/^\s*(-?\d+(?:\.\d+)?)/.exec(arg)?.[1]);
const NUM = '(-?\\d+(?:\\.\\d+)?)';
const WORLD = new RegExp(`^(\\d+)\\/(\\d+),${NUM}[\\d.]*,${NUM}`);

// RXPGuides map.lua names that are not zone names in the zone table (Forever is a 1.x client: no coordinate change).
const ZONE_ALIASES = { StormwindClassic: 'Stormwind City', StormwindNew: 'Stormwind City', EPLClassic: 'Eastern Plaguelands', EPLNew: 'Eastern Plaguelands' };
const CONTINENTS = { Kalimdor: 1414, 'Eastern Kingdoms': 1415 };

/** Zone name -> uiMapId from QuestieDB's areaIdToUiMapId.lua, whose zone rows end in `-- <Name>` (subzones in `-- A -> B`). */
export function zoneIds(source) {
  const ids = new Map(Object.entries(CONTINENTS));
  for (const m of source.matchAll(/^\s*\[\d+\]\s*=\s*(\d+),\s*--\s*([^\r\n]+?)\s*$/gm)) {
    if (!m[2].includes('->') && Number(m[1]) !== 0 && !ids.has(m[2])) ids.set(m[2], Number(m[1]));
  }
  return ids;
}

function resolveZone(name, zones) {
  if (/^\d+$/.test(name)) return Number(name);
  return zones?.get(ZONE_ALIASES[name] ?? name) ?? CONTINENTS[name];
}

function parsePoint(arg, zones) {
  const comment = /--c:([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  const zone = comment ? { zone: comment[1].trim(), zx: pct(comment[2]), zy: pct(comment[3]) } : {};
  const world = WORLD.exec(arg);
  if (world) return { kind: 'world', point: { uiMapId: Number(world[1]), instance: Number(world[2]), x: Number(world[3]), y: Number(world[4]), ...zone, space: 'world' } };
  const named = /^([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  if (named) {
    const name = named[1].trim();
    const uiMapId = resolveZone(name, zones);
    return { kind: 'zone', name, resolved: uiMapId !== undefined, point: { zone: name, zx: pct(named[2]), zy: pct(named[3]), uiMapId, space: 'map' } };
  }
  return { kind: 'unresolved' };
}

// Step tags that depend on the game mode: true keeps the step for this variant.
function keepForVariant(tags, variant) {
  if ('season' in tags && tags.season !== '0') return false;
  if ('som' in tags || 'ssf' in tags) return false;
  if ('hardcore' in tags && variant !== 'survival') return false;
  if ('softcore' in tags && variant === 'survival') return false;
  if ('xprate' in tags) {
    const m = /^([<>])\s*([\d.]+)/.exec(tags.xprate);
    if (m && !(m[1] === '<' ? 1 < Number(m[2]) : 1 > Number(m[2]))) return false;
  }
  return true;
}

function parseStep(lines, report, zones) {
  const step = { elements: [], guards: [], warnings: [] };
  const tags = {};
  for (const raw of lines) {
    const line = raw.trim();
    if (!line || line.startsWith('--')) continue;
    if (line.startsWith('#')) {
      const [, tag, value = ''] = /^#(\w+)\s*(.*)$/.exec(line) ?? [];
      tags[tag] = value.trim();
      continue;
    }
    if (line.startsWith('>>') || line.startsWith('+')) {
      const [body, filter] = splitFilter(line.replace(/^(>>|\+)/, ''));
      const text = clean(body);
      if (/cRXP_WARN_/.test(body)) step.warnings.push(text);
      else if (!step.text && !filter) step.text = text;
      continue;
    }
    const m = /^\.(\w+)\s*(.*)$/.exec(line);
    if (!m) continue;
    const [, directive, rest] = m;
    const [body, filter] = splitFilter(rest);
    const [arg, say] = body.split(/\s*>>\s*/);
    const words = say ? clean(say) : undefined;
    const withFilter = (e) => (filter ? { ...e, filter } : e);
    if (directive === 'goto') {
      const p = parsePoint(arg.trim(), zones);
      report[p.kind] += 1;
      if (p.kind === 'zone' && !p.resolved) {
        report.unresolved += 1;
        report.unresolvedZones[p.name] = (report.unresolvedZones[p.name] ?? 0) + 1;
      }
      if (p.point && !step.point) step.point = p.point;
    } else if (QUEST.has(directive)) {
      const [questId, objective] = arg.replace(/--.*/, '').split(',').map((x) => Number(x.trim()));
      step.elements.push(withFilter({ kind: directive, questId, ...(directive === 'complete' && objective ? { objective } : {}), ...(words ? { text: words } : {}) }));
    } else if (directive === 'collect') {
      const [, , questId, objective] = arg.replace(/--.*/, '').split(',').map((x) => Number(x.trim()));
      if (questId) step.elements.push(withFilter({ kind: 'complete', questId, ...(objective ? { objective } : {}) }));
      else report.ignored.collect = (report.ignored.collect ?? 0) + 1;
    } else if (directive === 'xp') {
      // RXPGuides functions.lua addon.functions.xp: "<N,skip" hides the step until level N is reached;
      // "N,skip" or ">N,skip" hides it once reached; "N-M" means M xp short of level N.
      const x = /^([<>]?)\s*(\d+)(?:([+-])(\d+))?\s*(,\s*-?\d+)?/.exec(arg.replace(/--.*/, '').trim());
      if (!x) report.ignored.xp = (report.ignored.xp ?? 0) + 1;
      else {
        const [, op, level, sign, amount, skip] = x;
        const xp = amount ? (sign === '-' ? -Number(amount) : Number(amount)) : undefined;
        const reached = { level: Number(level), ...(xp !== undefined ? { xp } : {}) };
        if (skip) step.guards.push(withFilter({ kind: op === '<' ? 'minlevel' : 'belowlevel', ...reached }));
        else step.elements.push(withFilter({ kind: 'xp', ...reached, ...(words ? { text: words } : {}) }));
      }
    } else if (GUARD.has(directive)) {
      step.guards.push({ kind: directive, questId: leadingNumber(arg) });
    } else if (directive === 'maxlevel') {
      step.guards.push({ kind: 'maxlevel', level: leadingNumber(arg) });
    } else if (TEXT.has(directive)) {
      step.elements.push(withFilter({ kind: 'text', text: words ?? directive }));
    } else if (IGNORED.has(directive)) {
      report.ignored[directive] = (report.ignored[directive] ?? 0) + 1;
    } else {
      report.unknown[directive] = (report.unknown[directive] ?? 0) + 1;
    }
  }
  if ('optional' in tags) step.optional = true;
  if (tags.completewith) step.completewith = tags.completewith;
  if (tags.label) step.label = tags.label;
  if (tags.requires) step.requires = tags.requires;
  return { step, tags };
}

function parseGuide(text, variant, faction, report, zones) {
  const [header, ...chunks] = text.split(/^\s*step\b/m);
  const guide = { variant, faction, steps: [] };
  for (const raw of header.split(/\r?\n/)) {
    const line = raw.trim();
    const tag = /^#(\w+)\s*(.*)$/.exec(line);
    if (tag && ['name', 'next', 'group', 'defaultfor', 'subgroup'].includes(tag[1])) guide[tag[1]] = tag[2].trim();
    else if (tag && tag[1] === 'hardcore') guide.variant = 'survival';
    else if (line.startsWith('<<')) guide.filter = line.slice(2).trim();
  }
  for (const chunk of chunks) {
    const [first, ...lines] = chunk.split(/\r?\n/);
    const { step, tags } = parseStep(lines, report, zones);
    const filter = /<<\s*(.+)$/.exec(first)?.[1]?.trim();
    if (filter) step.filter = filter;
    if (keepForVariant(tags, guide.variant)) guide.steps.push(step);
  }
  return guide;
}

const emptyReport = () => ({ listed: 0, skipped: 0, parsed: 0, world: 0, zone: 0, unresolved: 0, unresolvedZones: {}, ignored: {}, unknown: {} });

/** { guide, report } for one guide's text (the body of RXPGuides.RegisterGuide). */
export function compileGuideText(text, { variant = 'standard', faction, zones } = {}) {
  const report = emptyReport();
  return { guide: parseGuide(text, variant, faction, report, zones), report };
}

// The guide files GuideList-forever.xml lists that the route uses, each with its variant (standard or survival).
function routeFiles(rxpDir) {
  const list = readFileSync(join(rxpDir, 'Guides', 'GuideList-forever.xml'), 'utf8');
  return [...list.matchAll(/<Script file="([^"]+)"/g)].map((m) => {
    const file = m[1];
    const variant = file.startsWith('Guides/forever/') && !file.includes('/dungeon/') ? 'standard' : file.startsWith('Guides/SurvivalGuide/') ? 'survival' : null;
    return { file, variant, read: () => readFileSync(join(rxpDir, ...file.split('/')), 'utf8') };
  });
}

/** The installed RXPGuides version and a hash of the guide files the route compiles: { version, hash }. */
export function guideHash(rxpDir) {
  const hash = createHash('sha256');
  for (const f of routeFiles(rxpDir)) if (f.variant) hash.update(f.read());
  return { version: rxpVersion(rxpDir), hash: hash.digest('hex').slice(0, 16) };
}

const rxpVersion = (rxpDir) => /^## Version:\s*(\S+)/m.exec(readFileSync(join(rxpDir, 'RXPGuides.toc'), 'utf8'))?.[1] ?? 'unknown';

/**
 * { guides, report } for an RXPGuides folder: every guide GuideList-forever.xml lists, standard and survival.
 * `zones` (zoneIds) resolves `.goto Zone,x,y` names; a name it lacks counts as unresolved.
 */
export function compileRoutes(rxpDir, { zones } = {}) {
  const files = routeFiles(rxpDir);
  const report = { ...emptyReport(), listed: files.length };
  const guides = [];
  for (const { variant, read } of files) {
    if (!variant) { report.skipped += 1; continue; }
    const source = read();
    report.parsed += 1;
    const faction = /if faction == "Alliance" then return end/.test(source) ? 'Horde' : /if faction == "Horde" then return end/.test(source) ? 'Alliance' : undefined;
    for (const m of source.matchAll(/RXPGuides\.RegisterGuide\(\s*\[\[([\s\S]*?)\]\]\s*\)/g)) guides.push(parseGuide(m[1], variant, faction, report, zones));
  }
  Object.assign(report, guideHash(rxpDir));
  return { guides, report };
}

const lua = (v) => {
  if (Array.isArray(v)) return `{${v.map(lua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).filter(([, x]) => x !== undefined).map(([k, x]) => `${/^[A-Za-z_]\w*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(x)}`).join(',')}}`;
  if (typeof v === 'number' && !Number.isFinite(v)) throw new Error(`not a finite number: ${v}`);
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
};

/** Lua source for Generated/Route.lua: ns.GeneratedRoute = { guides, rxp = { version, hash } }. */
export function renderRouteLua({ guides, report }) {
  return [
    '-- Generated by tools/route.mjs from RXPGuides guide text. Do not edit; rerun the tool.',
    'local _, ns = ...',
    `ns.GeneratedRoute = ${lua({ guides, rxp: { version: report.version, hash: report.hash } })}`,
    '',
  ].join('\n');
}

// ---- Aggregate route: QuestieDB quests (from /taur dump quests all) ordered per faction, level band and zone.

const RACES = [[1, 'Human', 'Alliance'], [2, 'Orc', 'Horde'], [4, 'Dwarf', 'Alliance'], [8, 'NightElf', 'Alliance'],
  [16, 'Undead', 'Horde'], [32, 'Tauren', 'Horde'], [64, 'Gnome', 'Alliance'], [128, 'Troll', 'Horde'],
  [2 ** 32, 'Skyborne', 'Alliance'], [2 ** 33, 'Skyborne', 'Horde']];
const CLASSES = [[1, 'Warrior'], [2, 'Paladin'], [4, 'Hunter'], [8, 'Rogue'], [16, 'Priest'], [64, 'Shaman'], [128, 'Mage'], [256, 'Warlock'], [1024, 'Druid']];
const FACTION_LETTER = { Horde: 'H', Alliance: 'A' };
// QuestieDB src/corrections/enum/quests.lua: questFlags RAID 64, DAILY 4096, WEEKLY 32768, MONTHLY 65536; specialFlags REPEATABLE 1.
const QUEST_FLAG = { raid: 64, periodic: [4096, 32768, 65536] };
const DANGER_RADIUS = 0.05;
const DANGER_LEVELS = 3;
const VERB = { creature: 'Kill', object: 'Use', item: 'Collect' };

/** Bit test without 32-bit truncation: Forever's Skyborne race bits are 2^32 and 2^33. */
const hasBit = (mask, bit) => Math.floor((mask ?? 0) / bit) % 2 === 1;

/** The `<<` filter for a quest's race and class masks in one faction, '' for no filter, or null when it is not for the faction. */
function questFilter(quest, faction) {
  const parts = [];
  if (quest.races) {
    const races = RACES.filter(([bit, , f]) => f === faction && hasBit(quest.races, bit)).map(([, name]) => name);
    if (!races.length) return null;
    // A mask with every classic race of the faction is the whole faction, Skyborne included (older masks lack its bit).
    const classic = RACES.filter(([bit, name, f]) => f === faction && name !== 'Skyborne' && hasBit(quest.races, bit)).length;
    if (classic < 4) parts.push(races.join('/'));
  }
  if (quest.classes) {
    const classes = CLASSES.filter(([bit]) => hasBit(quest.classes, bit)).map(([, name]) => name);
    if (classes.length && classes.length < CLASSES.length) parts.push(classes.join('/'));
  }
  return parts.map((p) => (p.includes('/') ? `(${p})` : p)).join(' ');
}

/** Why a quest cannot be on a solo leveling route, or null. `routable` holds the uiMapIds of every band zone. */
function exclusion(quest, xp, routable) {
  if (hasBit(quest.flags, QUEST_FLAG.raid)) return 'raid';
  if (quest.skill) return 'profession';
  if (hasBit(quest.special, 1) || QUEST_FLAG.periodic.some((bit) => hasBit(quest.flags, bit))) return 'repeatable';
  if ((quest.objectives ?? []).some((o) => o.elite)) return 'elite';
  const known = xp.get(quest.id);
  if (known && known[1] <= 0) return 'noxp';
  const onRoute = (points) => (points ?? []).some((p) => routable.has(p.uiMapId));
  if (!onRoute(quest.starts) || !onRoute(quest.ends) || !(quest.objectives ?? []).every((o) => onRoute(o.points))) return 'unroutable';
  return null;
}

const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

/** The point of `points` nearest `from` on the same map, and its distance (10 + when only other maps have one). */
function nearest(points, from) {
  let best = null;
  let bestDistance = Infinity;
  for (const p of points) {
    const d = from && p.uiMapId === from.uiMapId ? distance(p, from) : 10;
    if (d < bestDistance) [best, bestDistance] = [p, d];
  }
  return [best, bestDistance];
}

/** Every quest's accept, objectives and turn-in, each after what it needs, nearest open point next. */
function orderTasks(quests, start) {
  const tasks = [];
  const inZone = new Set(quests.map((q) => q.id));
  for (const q of quests) {
    const pre = [...(q.preQuestGroup ?? []), ...(q.preQuestSingle ?? []).slice(0, 1)].filter((p) => inZone.has(p)).map((p) => `turnin:${p}`);
    tasks.push({ key: `accept:${q.id}`, kind: 'accept', quest: q, points: q.starts, after: pre });
    (q.objectives ?? []).forEach((o, i) => tasks.push({ key: `complete:${q.id}:${i + 1}`, kind: 'complete', quest: q, objective: o, index: i + 1, points: o.points, after: [`accept:${q.id}`] }));
    tasks.push({ key: `turnin:${q.id}`, kind: 'turnin', quest: q, points: q.ends, after: [`accept:${q.id}`, ...(q.objectives ?? []).map((_, i) => `complete:${q.id}:${i + 1}`)] });
  }
  const done = new Set();
  const out = [];
  let at = start;
  let left = tasks;
  while (left.length) {
    const open = left.filter((t) => t.after.every((k) => done.has(k)));
    let pick = null;
    let pickDistance = Infinity;
    for (const t of open.length ? open : left) {
      const [point, d] = nearest(t.points, at);
      if (d < pickDistance) [pick, pickDistance] = [{ task: t, point }, d];
    }
    out.push(pick);
    done.add(pick.task.key);
    at = pick.point;
    left = left.filter((t) => t !== pick.task);
  }
  return out;
}

function dangersNear(point, npcs, faction, band) {
  const letter = FACTION_LETTER[faction];
  const found = [];
  for (const npc of npcs) {
    if ((npc.friendly ?? '').includes(letter)) continue;
    const elite = npc.rank >= 1 && npc.rank <= 3;
    if (!elite && !((npc.maxLevel ?? 0) >= band.from + DANGER_LEVELS)) continue;
    const [p, d] = nearest(npc.points ?? [], point);
    if (p && d <= DANGER_RADIUS) found.push({ d, danger: { name: npc.name, level: npc.maxLevel, elite } });
  }
  return found.sort((a, b) => a.d - b.d || a.danger.name.localeCompare(b.danger.name)).slice(0, 3).map((f) => f.danger);
}

function toStep({ task, point }, filter, xp, npcs, faction, band) {
  const q = task.quest;
  const element = { kind: task.kind, questId: q.id, text: q.name };
  const step = { point: { uiMapId: point.uiMapId, zx: point.x, zy: point.y, space: 'map' }, elements: [element], guards: [], warnings: [] };
  if (task.kind === 'accept') {
    step.text = 'Accept';
    const reward = xp.get(q.id)?.[1];
    if (reward) element.text = `${q.name} (${reward} xp)`;
    if (q.requiredLevel) step.guards.push({ kind: 'minlevel', level: q.requiredLevel });
    for (const p of q.preQuestGroup ?? []) step.guards.push({ kind: 'isQuestTurnedIn', questId: p });
    if (q.preQuestSingle?.length) step.guards.push({ kind: 'anyTurnedIn', questIds: q.preQuestSingle });
    if (q.exclusiveTo?.length) step.guards.push({ kind: 'noneTurnedIn', questIds: q.exclusiveTo });
  } else if (task.kind === 'complete') {
    const o = task.objective;
    element.objective = task.index;
    step.text = `${VERB[o.kind] ?? 'Complete'} ${o.text ?? o.name ?? q.name}${o.count > 1 ? ` x${o.count}` : ''}`;
  } else {
    step.text = 'Turn in';
  }
  if (filter) step.filter = filter;
  step.dangers = dangersNear(point, npcs, faction, band);
  return step;
}

/**
 * The aggregate route: per faction, one guide per level band and zone of `leveling` (data/research/leveling-zones.json),
 * holding the band's quests for that faction (race and class quests filtered), ordered nearest-first.
 * `maps` = data/quests/*.json rows, `zones` = zone name -> uiMapId, `xp` = QuestXP id -> [level, xp].
 */
export function buildAggregate({ maps, leveling, zones, xp }) {
  const quests = new Map();
  const npcs = new Map();
  for (const map of maps) {
    for (const q of map.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
    for (const n of map.npcs ?? []) npcs.set(n.id, { ...n, points: [...(npcs.get(n.id)?.points ?? []), ...(n.points ?? [])] });
  }
  const unresolved = new Set();
  const bandZones = (band) => band.zones.flatMap((name) => {
    const uiMapId = zones.get(name);
    if (uiMapId === undefined) unresolved.add(name);
    return uiMapId === undefined ? [] : [[name, uiMapId]];
  });
  const routable = new Set(Object.values(leveling.factions).flatMap((bands) => bands.flatMap((b) => bandZones(b).map(([, id]) => id))));
  const report = { excluded: {} };
  const usable = [];
  for (const q of [...quests.values()].sort((a, b) => a.id - b.id)) {
    const why = exclusion(q, xp, routable);
    if (why) report.excluded[why] = (report.excluded[why] ?? 0) + 1;
    else usable.push(q);
  }
  const allNpcs = [...npcs.values()];
  const factions = {};
  for (const [faction, bands] of Object.entries(leveling.factions)) {
    const guides = [];
    const placed = new Set();
    for (const band of bands) {
      for (const [zone, uiMapId] of bandZones(band)) {
        const here = usable.filter((q) => {
          const level = q.level > 0 ? q.level : q.requiredLevel;
          return !placed.has(q.id) && level >= band.from && level <= band.to && questFilter(q, faction) !== null
            && q.starts.some((p) => p.uiMapId === uiMapId);
        });
        if (!here.length) continue;
        here.forEach((q) => placed.add(q.id));
        const first = [...here].sort((a, b) => a.level - b.level || a.id - b.id)[0];
        const start = first.starts.find((p) => p.uiMapId === uiMapId);
        const mapNpcs = allNpcs.filter((n) => (n.points ?? []).some((p) => p.uiMapId === uiMapId));
        const steps = orderTasks(here, start).map((t) => toStep(t, questFilter(t.task.quest, faction), xp, mapNpcs, faction, band));
        guides.push({ name: `${band.from}-${band.to} ${zone}`, faction, from: band.from, to: band.to, zone, uiMapId, source: `QuestieDB;leveling-zones ${band.source ?? ''}`.trim(), steps });
      }
    }
    const offband = usable.filter((q) => !placed.has(q.id) && questFilter(q, faction) !== null).length;
    factions[faction] = guides;
    report[faction] = {
      bands: bands.length, maxLevel: Math.max(...bands.map((b) => b.to)), guides: guides.length,
      quests: placed.size, steps: guides.reduce((n, g) => n + g.steps.length, 0), offband,
    };
  }
  report.unresolvedZones = [...unresolved].sort();
  return { factions, asOf: leveling.asOf, sources: leveling.sources, report };
}

/** data/quests/<uiMapId>.json rows (tools/snapshot.mjs --all), or [] when the folder is missing or empty. */
export function readQuestData(dir) {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).filter((f) => f.endsWith('.json')).sort().map((f) => JSON.parse(readFileSync(join(dir, f), 'utf8')));
}

/** QuestXP.db as questId -> [level, xp]: QuestieDB's xpDB-classic.lua, then xpDB-traces.lua over it (its TOC order). */
export async function readQuestXp(dir) {
  const files = ['xpDB-classic.lua', 'xpDB-traces.lua'].map((f) => join(dir, f)).filter((f) => existsSync(f));
  const source = ['__qxp = {}', 'QuestieLoader = { ImportModule = function() return __qxp end }',
    ...files.map((f) => `do\n${readFileSync(f, 'utf8')}\nend`)].join('\n');
  const { __qxp } = await readGlobals(source, ['__qxp']);
  return new Map(Object.entries(__qxp.db ?? {}).map(([id, v]) => [Number(id), v]));
}

/** Lua source for Generated/Aggregate.lua: ns.GeneratedAggregate = { asOf, sources, factions }. */
export function renderAggregateLua({ factions, asOf, sources }) {
  return [
    '-- Generated by tools/route.mjs --aggregate from QuestieDB quest data and data/research/leveling-zones.json. Do not edit; rerun the tool.',
    'local _, ns = ...',
    `ns.GeneratedAggregate = ${lua({ asOf, sources, factions })}`,
    '',
  ].join('\n');
}

const NO_DATA = (dir) => [
  `no quest data in ${dir}; the aggregate route needs a dump from the game first:`,
  '  1. in game: /taur dump quests all, and wait for "Tauracle: dump done"',
  '  2. /reload, then quit the game',
  '  3. node tools/snapshot.mjs --all',
  '  4. node tools/route.mjs --aggregate',
].join('\n');

async function aggregateMain({ data, out }) {
  const maps = readQuestData(data);
  if (!maps.length) {
    console.error(NO_DATA(data));
    process.exitCode = 1;
    return;
  }
  const questie = join(addonRoot, 'Tauracle_QuestieDB', 'support', 'Forever');
  const built = buildAggregate({
    maps,
    leveling: JSON.parse(readFileSync(join(repoRoot, 'data', 'research', 'leveling-zones.json'), 'utf8')),
    zones: zoneIds(readFileSync(join(questie, 'Zones', 'areaIdToUiMapId.lua'), 'utf8')),
    xp: await readQuestXp(join(questie, 'QuestXP')),
  });
  mkdirSync(join(out, '..'), { recursive: true });
  writeFileSync(`${out}.tmp`, renderAggregateLua(built));
  renameSync(`${out}.tmp`, out);
  const r = built.report;
  for (const faction of Object.keys(built.factions)) {
    const f = r[faction];
    console.log(`faction=${faction} bands=${f.bands} maxLevel=${f.maxLevel} guides=${f.guides} quests=${f.quests} steps=${f.steps} offband=${f.offband}`);
  }
  console.log(`maps=${maps.length} excluded=${Object.entries(r.excluded).map(([k, n]) => `${k}:${n}`).join(',')}`);
  if (r.unresolvedZones.length) console.error(`unresolved zones: ${r.unresolvedZones.join(', ')}`);
}

const { values: cli } = import.meta.main
  ? parseArgs({ options: { aggregate: { type: 'boolean' }, data: { type: 'string' }, out: { type: 'string' } } })
  : { values: {} };

if (import.meta.main && cli.aggregate) {
  await aggregateMain({
    data: cli.data ?? join(repoRoot, 'data', 'quests'),
    out: cli.out ?? join(addonRoot, 'Tauracle', 'Generated', 'Aggregate.lua'),
  });
} else if (import.meta.main) {
  const addons = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  const zones = zoneIds(readFileSync(join(addons, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), 'utf8'));
  const compiled = compileRoutes(join(addons, 'RXPGuides'), { zones });
  const r = compiled.report;
  const steps = compiled.guides.reduce((n, g) => n + g.steps.length, 0);
  const dest = join(addonRoot, 'Tauracle', 'Generated', 'Route.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(`${dest}.tmp`, renderRouteLua(compiled));
  renameSync(`${dest}.tmp`, dest);
  console.log(`listed=${r.listed} skipped=${r.skipped} parsed=${r.parsed} guides=${compiled.guides.length} steps=${steps} world=${r.world} zone=${r.zone} unresolved=${r.unresolved} unknown=${Object.keys(r.unknown).length} version=${r.version} hash=${r.hash}`);
  console.log(`ignored=${Object.entries(r.ignored).map(([k, n]) => `${k}:${n}`).join(',')}`);
  if (r.unresolved) console.error(`unresolved zones: ${JSON.stringify(r.unresolvedZones)}`);
  if (Object.keys(r.unknown).length || r.unresolved) {
    console.error(`unknown directives: ${JSON.stringify(r.unknown)}`);
    process.exitCode = 1;
  }
}
