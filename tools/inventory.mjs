import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  realpathSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";

import { loadedFiles, scanActingCalls } from "./addon-scan.mjs";
import { loadConfig, repoRoot, tocInterface } from "./config.mjs";
import { printLine } from "./print.mjs";

const FOREVER_INTERFACE = tocInterface();

const subdirs = (dir) =>
  readdirSync(dir)
    .filter((d) => statSync(join(dir, d)).isDirectory())
    .sort();

const FOREVER_GAME_TYPE = "camelot";

function loadsOnForever(conditions) {
  for (const [, kind, types] of conditions.matchAll(
    /\[(AllowLoadGameType|ExcludeLoadGameType)\s+([^\]]*)\]/gi,
  )) {
    const listed = types
      .split(",")
      .map((t) => t.trim().toLowerCase())
      .includes(FOREVER_GAME_TYPE);
    if (kind.toLowerCase() === "allowloadgametype" ? !listed : listed) return false;
  }
  return true;
}

const stripBom = (text) => (text.charCodeAt(0) === 0xfeff ? text.slice(1) : text);

function tocHeaders(path) {
  const headers = {};
  for (const line of stripBom(readFileSync(path, "utf8")).split(/\r?\n/)) {
    const m = /^##\s*([^:]+?)\s*:\s*(.*?)\s*((?:\[[^\]]*\]\s*)*)$/.exec(line);
    if (m && !(m[1] in headers) && loadsOnForever(m[3])) headers[m[1]] = m[2];
  }
  return headers;
}

function readTocs(dir) {
  return readdirSync(dir)
    .filter((f) => f.toLowerCase().endsWith(".toc"))
    .sort()
    .map((file) => {
      const headers = tocHeaders(join(dir, file));
      const interfaces = (headers.Interface ?? "")
        .split(",")
        .map((v) => Number(v.trim()))
        .filter(Number.isFinite)
        .filter((v) => v > 0);
      return { file, headers, interfaces, has16001: interfaces.includes(FOREVER_INTERFACE) };
    });
}

const LICENSES = [
  { re: /MIT License/i, name: () => "MIT License" },
  {
    re: /GNU LESSER GENERAL PUBLIC LICENSE\s+Version (\d)/i,
    name: (m) => `GNU Lesser General Public License v${m[1]}`,
  },
  {
    re: /GNU (?:AFFERO )?GENERAL PUBLIC LICENSE\s+Version (\d)/i,
    name: (m) => `GNU General Public License v${m[1]}`,
  },
  { re: /GNU General Public License/i, name: () => "GNU General Public License" },
  { re: /Apache License,?\s+Version ([\d.]+)/i, name: (m) => `Apache License ${m[1]}` },
  {
    re: /Mozilla Public License,?\s+(?:Version|v\.?)\s*([\d.]+)/i,
    name: (m) => `Mozilla Public License ${m[1]}`,
  },
  { re: /Creative Commons (Attribution[\w\- ]*?\d\.\d)/i, name: (m) => `Creative Commons ${m[1]}` },
  { re: /BSD (?:\d-Clause )?License/i, name: (m) => m[0] },
  { re: /This is free and unencumbered software/i, name: () => "The Unlicense" },
  { re: /Custom License/i, name: () => "Custom License" },
  { re: /All Rights Reserved/i, name: () => "All Rights Reserved" },
];

function detectLicense(dir) {
  const file = readdirSync(dir)
    .sort()
    .find((f) => /^(licen[cs]e|copying)(\.\w+)?$/i.test(f));
  if (!file) return "none found";
  const text = readFileSync(join(dir, file), "utf8");
  let best = null;
  for (const { re, name } of LICENSES) {
    const m = re.exec(text);
    if (m && (!best || m.index < best.index)) best = { index: m.index, name: name(m) };
  }
  return { file, name: best ? best.name : "unrecognized" };
}

function readAddonStates(listPath) {
  const states = new Map();
  for (const line of readFileSync(listPath, "utf8").split(/\r?\n/)) {
    const m = /^\s*(.+?)\s*:\s*(enabled|disabled)\s*$/i.exec(line);
    if (m) states.set(m[1].toLowerCase(), m[2].toLowerCase());
  }
  return states;
}

function readRealmCharacters(realmDir, realm, out) {
  for (const character of subdirs(realmDir)) {
    const listPath = join(realmDir, character, "AddOns.txt");
    if (existsSync(listPath)) out[`${realm}/${character}`] = readAddonStates(listPath);
  }
}

function readCharacters(wtfDir) {
  const accountRoot = join(wtfDir, "Account");
  const out = {};
  if (!existsSync(accountRoot)) return out;
  for (const account of subdirs(accountRoot)) {
    const accountDir = join(accountRoot, account);
    for (const realm of subdirs(accountDir))
      readRealmCharacters(join(accountDir, realm), realm, out);
  }
  return out;
}

const stripColor = (s) => s.replace(/\|c[0-9a-fA-F]{8}|\|r/g, "");
const list = (s) =>
  s
    ? s
        .split(",")
        .map((v) => v.trim())
        .filter(Boolean)
    : [];

function embeddedLibraries(dir) {
  return readdirSync(dir)
    .filter((d) => /^(libs|libraries)$/i.test(d) && statSync(join(dir, d)).isDirectory())
    .flatMap((d) => subdirs(join(dir, d)))
    .sort();
}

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
  const rank = (t) =>
    (t.has16001 ? 2 : 0) + (t.file.toLowerCase() === `${name.toLowerCase()}.toc` ? 1 : 0);
  const ordered = [...tocs].sort((a, b) => rank(b) - rank(a));
  const header = (...keys) => {
    for (const toc of ordered)
      for (const key of keys) if (toc.headers[key]) return toc.headers[key];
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
    title: text("Title"),
    notes: text("Notes"),
    version: header("Version"),
    author: header("Author"),
    dependencies: {
      required: list(header("Dependencies", "RequiredDeps", "Dependancies")),
      optional: list(header("OptionalDeps", "OptionalDependencies")),
    },
    savedVariables: list(header("SavedVariables")),
    savedVariablesPerCharacter: list(header("SavedVariablesPerCharacter")),
    libraries: embeddedLibraries(dir),
    loadedFileCount: loadedFiles(dir).length,
    newestFileDate: newestFileDate(dir),
    license: detectLicense(dir),
    actingCalls: { found: hits.length > 0, hits },
    characters: Object.fromEntries(
      Object.entries(characters).map(([who, states]) => [
        who,
        states.get(name.toLowerCase()) ?? "not listed",
      ]),
    ),
  };
}

export function buildInventory(addonsDir, wtfDir) {
  const characters = readCharacters(wtfDir);
  const actingHits = new Map();
  for (const hit of scanActingCalls(addonsDir).filter((h) => h.shape !== "quoted")) {
    const [addon, ...rest] = hit.file.split("/");
    if (!actingHits.has(addon)) actingHits.set(addon, []);
    actingHits.get(addon).push({ file: rest.join("/"), line: hit.line, match: hit.match });
  }
  return subdirs(addonsDir).map((name) => describe(addonsDir, name, characters, actingHits));
}

if (import.meta.main) {
  const { wowRoot } = loadConfig();
  const addonsDir = join(wowRoot, "Interface", "AddOns");
  const inventory = buildInventory(addonsDir, join(wowRoot, "WTF"));
  const outDir = join(repoRoot, ".work", "tauracle");
  mkdirSync(outDir, { recursive: true });
  writeFileSync(join(outDir, "inventory.json"), `${JSON.stringify(inventory, null, 2)}\n`);
  const folders = readdirSync(addonsDir, { withFileTypes: true }).filter(
    (d) =>
      d.isDirectory() || (d.isSymbolicLink() && statSync(join(addonsDir, d.name)).isDirectory()),
  ).length;
  const entries = new Set(inventory.map((e) => e.name)).size;
  printLine(`folders=${folders} entries=${entries}`);
  process.exitCode = folders === entries && entries === inventory.length ? 0 : 1;
}
