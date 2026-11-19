// Mechanical facts about every installed addon folder, for the classified inventory report.
import { existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { loadedFiles, scanActingCalls } from './addon-scan.mjs';
import { loadConfig, repoRoot } from './config.mjs';

const FOREVER_INTERFACE = 16001;

const subdirs = (dir) => readdirSync(dir).filter((d) => statSync(join(dir, d)).isDirectory()).sort();

// The Forever client loads TOC lines as game type `camelot` (Details_Camelot.toc carries Interface 16001).
const FOREVER_GAME_TYPE = 'camelot';

/** False when a line's `[AllowLoadGameType ...]` / `[ExcludeLoadGameType ...]` conditions rule Forever out. */
function loadsOnForever(conditions) {
  for (const [, kind, types] of conditions.matchAll(/\[(AllowLoadGameType|ExcludeLoadGameType)\s+([^\]]*)\]/gi)) {
    const listed = types.split(',').map((t) => t.trim().toLowerCase()).includes(FOREVER_GAME_TYPE);
    if (kind.toLowerCase() === 'allowloadgametype' ? !listed : listed) return false;
  }
  return true;
}

const stripBom = (text) => (text.charCodeAt(0) === 0xfeff ? text.slice(1) : text);

/** `## Key: value` header lines of a TOC, keys as written; a leading BOM is ignored. */
function tocHeaders(path) {
  const headers = {};
  for (const line of stripBom(readFileSync(path, 'utf8')).split(/\r?\n/)) {
    const m = /^##\s*([^:]+?)\s*:\s*(.*?)\s*((?:\[[^\]]*\]\s*)*)$/.exec(line);
    if (m && !(m[1] in headers) && loadsOnForever(m[3])) headers[m[1]] = m[2];
  }
  return headers;
}

function readTocs(dir) {
  return readdirSync(dir)
    .filter((f) => f.toLowerCase().endsWith('.toc'))
    .sort()
    .map((file) => {
      const headers = tocHeaders(join(dir, file));
      const interfaces = (headers.Interface ?? '').split(',').map((v) => Number(v.trim())).filter(Number.isFinite).filter((v) => v > 0);
      return { file, headers, interfaces, has16001: interfaces.includes(FOREVER_INTERFACE) };
    });
}

const LICENSES = [
  { re: /MIT License/i, name: () => 'MIT License' },
  { re: /GNU LESSER GENERAL PUBLIC LICENSE\s+Version (\d)/i, name: (m) => `GNU Lesser General Public License v${m[1]}` },
  { re: /GNU (?:AFFERO )?GENERAL PUBLIC LICENSE\s+Version (\d)/i, name: (m) => `GNU General Public License v${m[1]}` },
  { re: /GNU General Public License/i, name: () => 'GNU General Public License' },
  { re: /Apache License,?\s+Version ([\d.]+)/i, name: (m) => `Apache License ${m[1]}` },
  { re: /Mozilla Public License,?\s+(?:Version|v\.?)\s*([\d.]+)/i, name: (m) => `Mozilla Public License ${m[1]}` },
  { re: /Creative Commons (Attribution[\w\- ]*?\d\.\d)/i, name: (m) => `Creative Commons ${m[1]}` },
  { re: /BSD (?:\d-Clause )?License/i, name: (m) => m[0] },
  { re: /This is free and unencumbered software/i, name: () => 'The Unlicense' },
  { re: /Custom License/i, name: () => 'Custom License' },
  { re: /All Rights Reserved/i, name: () => 'All Rights Reserved' },
];

/** The first license file in the addon root and the license name that appears earliest in it. */
function detectLicense(dir) {
  const file = readdirSync(dir).sort().find((f) => /^(licen[cs]e|copying)(\.\w+)?$/i.test(f));
  if (!file) return 'none found';
  const text = readFileSync(join(dir, file), 'utf8');
  let best = null;
  for (const { re, name } of LICENSES) {
    const m = re.exec(text);
    if (m && (!best || m.index < best.index)) best = { index: m.index, name: name(m) };
  }
  return { file, name: best ? best.name : 'unrecognized' };
}

/** `<realm>/<character>` to a map of lower-cased addon name to `enabled` or `disabled`, from WTF/Account/*\/*\/*\/AddOns.txt. */
function readCharacters(wtfDir) {
  const accountRoot = join(wtfDir, 'Account');
  const out = {};
  if (!existsSync(accountRoot)) return out;
  for (const account of subdirs(accountRoot)) {
    for (const realm of subdirs(join(accountRoot, account))) {
      for (const character of subdirs(join(accountRoot, account, realm))) {
        const list = join(accountRoot, account, realm, character, 'AddOns.txt');
        if (!existsSync(list)) continue;
        const states = new Map();
        for (const line of readFileSync(list, 'utf8').split(/\r?\n/)) {
          const m = /^\s*(.+?)\s*:\s*(enabled|disabled)\s*$/i.exec(line);
          if (m) states.set(m[1].toLowerCase(), m[2].toLowerCase());
        }
        out[`${realm}/${character}`] = states;
      }
    }
  }
  return out;
}

const stripColor = (s) => s.replace(/\|c[0-9a-fA-F]{8}|\|r/g, '');
const list = (s) => (s ? s.split(',').map((v) => v.trim()).filter(Boolean) : []);

/** Folder names under the addon's Libs, libs or libraries folder. */
function embeddedLibraries(dir) {
  return readdirSync(dir)
    .filter((d) => /^(libs|libraries)$/i.test(d) && statSync(join(dir, d)).isDirectory())
    .flatMap((d) => subdirs(join(dir, d)))
    .sort();
}

/** ISO date of the newest file modification anywhere under `dir`, following links once. */
function newestFileDate(dir) {
  let newest = 0;
  const seen = new Set();
  const walk = (d) => {
    const real = realpathSync(d);
    if (seen.has(real)) return;
    seen.add(real);
    for (const f of readdirSync(d)) {
      const p = join(d, f);
      const s = statSync(p);
      if (s.isDirectory()) walk(p);
      else if (s.mtimeMs > newest) newest = s.mtimeMs;
    }
  };
  walk(dir);
  return newest ? new Date(newest).toISOString().slice(0, 10) : null;
}

function describe(addonsDir, name, characters, actingHits) {
  const dir = join(addonsDir, name);
  const tocs = readTocs(dir);
  const rank = (t) => (t.has16001 ? 2 : 0) + (t.file.toLowerCase() === `${name.toLowerCase()}.toc` ? 1 : 0);
  const ordered = [...tocs].sort((a, b) => rank(b) - rank(a));
  const header = (...keys) => {
    for (const toc of ordered) for (const key of keys) if (toc.headers[key]) return toc.headers[key];
    return null;
  };
  const text = (key) => {
    const v = header(key);
    return v === null ? null : stripColor(v);
  };
  const hits = actingHits.get(name) ?? [];
  return {
    name,
    tocs: tocs.map(({ file, interfaces, has16001 }) => ({ file, interfaces, has16001 })),
    supports16001: tocs.some((t) => t.has16001),
    title: text('Title'),
    notes: text('Notes'),
    version: header('Version'),
    author: header('Author'),
    dependencies: {
      required: list(header('Dependencies', 'RequiredDeps', 'Dependancies')),
      optional: list(header('OptionalDeps', 'OptionalDependencies')),
    },
    savedVariables: list(header('SavedVariables')),
    savedVariablesPerCharacter: list(header('SavedVariablesPerCharacter')),
    libraries: embeddedLibraries(dir),
    loadedFileCount: loadedFiles(dir).length,
    newestFileDate: newestFileDate(dir),
    license: detectLicense(dir),
    actingCalls: { found: hits.length > 0, hits },
    characters: Object.fromEntries(
      Object.entries(characters).map(([who, states]) => [who, states.get(name.toLowerCase()) ?? 'not listed']),
    ),
  };
}

/** One entry per folder in `addonsDir`; `wtfDir` is the game's WTF folder. */
export function buildInventory(addonsDir, wtfDir) {
  const characters = readCharacters(wtfDir);
  const actingHits = new Map();
  // A quoted name (a label, an event) is not a call in another addon; Tauracle's own scan counts it.
  for (const hit of scanActingCalls(addonsDir).filter((h) => h.shape !== 'quoted')) {
    const [addon, ...rest] = hit.file.split('/');
    if (!actingHits.has(addon)) actingHits.set(addon, []);
    actingHits.get(addon).push({ file: rest.join('/'), line: hit.line, match: hit.match });
  }
  return subdirs(addonsDir).map((name) => describe(addonsDir, name, characters, actingHits));
}

if (import.meta.main) {
  const { wowRoot } = loadConfig();
  const addonsDir = join(wowRoot, 'Interface', 'AddOns');
  const inventory = buildInventory(addonsDir, join(wowRoot, 'WTF'));
  const outDir = join(repoRoot, '.work', 'wow-forever-addon');
  mkdirSync(outDir, { recursive: true });
  writeFileSync(join(outDir, 'inventory.json'), `${JSON.stringify(inventory, null, 2)}\n`);
  const folders = readdirSync(addonsDir, { withFileTypes: true }).filter(
    (d) => d.isDirectory() || (d.isSymbolicLink() && statSync(join(addonsDir, d.name)).isDirectory()),
  ).length;
  const entries = new Set(inventory.map((e) => e.name)).size;
  console.log(`folders=${folders} entries=${entries}`);
  process.exitCode = folders === entries && entries === inventory.length ? 0 : 1;
}
