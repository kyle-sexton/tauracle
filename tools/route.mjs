// Compiles RestedXP's Forever guides (plain step text in RXPGuides/Guides) into Tauracle's route data,
// addon/Tauracle/Generated/Route.lua. RXPGuides' own code never loads; only its guide text is read.
// Usage: node tools/route.mjs        (reads the installed RXPGuides, writes Generated/Route.lua)
// Compile settings are fixed per variant: standard = softcore, no season, auction house, normal XP rate;
// survival (Guides/SurvivalGuide) = hardcore. Every directive is either used, counted as ignored, or
// counted as unknown; the CLI fails on any unknown directive.
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, loadConfig } from './config.mjs';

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

function parsePoint(arg) {
  const comment = /--c:([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  const zone = comment ? { zone: comment[1].trim(), zx: pct(comment[2]), zy: pct(comment[3]) } : {};
  const world = /^(\d+)\/(\d+),(-?[\d.]+),(-?[\d.]+)/.exec(arg);
  if (world) return { kind: 'world', point: { uiMapId: Number(world[1]), instance: Number(world[2]), x: Number(world[3]), y: Number(world[4]), ...zone } };
  const named = /^([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  if (named) return { kind: 'zone', point: { zone: named[1].trim(), zx: pct(named[2]), zy: pct(named[3]) } };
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

function parseStep(lines, report) {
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
      const p = parsePoint(arg.trim());
      report[p.kind] += 1;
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
      step.guards.push({ kind: directive, questId: Number(arg.split(',')[0]) });
    } else if (directive === 'maxlevel') {
      step.guards.push({ kind: 'maxlevel', level: Number(arg) });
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

function parseGuide(text, variant, faction, report) {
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
    const { step, tags } = parseStep(lines, report);
    const filter = /<<\s*(.+)$/.exec(first)?.[1]?.trim();
    if (filter) step.filter = filter;
    if (keepForVariant(tags, guide.variant)) guide.steps.push(step);
  }
  return guide;
}

/** { guides, report } for an RXPGuides folder: every guide GuideList-forever.xml lists, standard and survival. */
export function compileRoutes(rxpDir) {
  const list = readFileSync(join(rxpDir, 'Guides', 'GuideList-forever.xml'), 'utf8');
  const files = [...list.matchAll(/<Script file="([^"]+)"/g)].map((m) => m[1]);
  const report = { listed: files.length, skipped: 0, parsed: 0, world: 0, zone: 0, unresolved: 0, ignored: {}, unknown: {} };
  const hash = createHash('sha256');
  const guides = [];
  for (const file of files) {
    const variant = file.startsWith('Guides/forever/') && !file.includes('/dungeon/') ? 'standard' : file.startsWith('Guides/SurvivalGuide/') ? 'survival' : null;
    if (!variant) { report.skipped += 1; continue; }
    const source = readFileSync(join(rxpDir, ...file.split('/')), 'utf8');
    hash.update(source);
    report.parsed += 1;
    const faction = /if faction == "Alliance" then return end/.test(source) ? 'Horde' : /if faction == "Horde" then return end/.test(source) ? 'Alliance' : undefined;
    for (const m of source.matchAll(/RXPGuides\.RegisterGuide\(\s*\[\[([\s\S]*?)\]\]\s*\)/g)) guides.push(parseGuide(m[1], variant, faction, report));
  }
  const toc = readFileSync(join(rxpDir, 'RXPGuides.toc'), 'utf8');
  report.version = /^## Version:\s*(\S+)/m.exec(toc)?.[1] ?? 'unknown';
  report.hash = hash.digest('hex').slice(0, 16);
  return { guides, report };
}

const lua = (v) => {
  if (Array.isArray(v)) return `{${v.map(lua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).filter(([, x]) => x !== undefined).map(([k, x]) => `${/^[A-Za-z_]\w*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(x)}`).join(',')}}`;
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

if (import.meta.main) {
  const rxpDir = join(loadConfig().wowRoot, 'Interface', 'AddOns', 'RXPGuides');
  const compiled = compileRoutes(rxpDir);
  const r = compiled.report;
  const steps = compiled.guides.reduce((n, g) => n + g.steps.length, 0);
  const dest = join(addonRoot, 'Tauracle', 'Generated', 'Route.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(`${dest}.tmp`, renderRouteLua(compiled));
  renameSync(`${dest}.tmp`, dest);
  console.log(`listed=${r.listed} skipped=${r.skipped} parsed=${r.parsed} guides=${compiled.guides.length} steps=${steps} world=${r.world} zone=${r.zone} unresolved=${r.unresolved} unknown=${Object.keys(r.unknown).length} version=${r.version} hash=${r.hash}`);
  console.log(`ignored=${Object.entries(r.ignored).map(([k, n]) => `${k}:${n}`).join(',')}`);
  if (Object.keys(r.unknown).length) {
    console.error(`unknown directives: ${JSON.stringify(r.unknown)}`);
    process.exitCode = 1;
  }
}
