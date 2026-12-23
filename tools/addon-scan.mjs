import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';

const actingList = JSON.parse(readFileSync(join(import.meta.dirname, 'acting-apis.json'), 'utf8'));
export const ACTING_APIS = actingList.apis;
/** { call: file }: each acting call the player allowed (AC10) and the one ClientApi file allowed to make it. */
export const AUTOMATION = actingList.automation;
/** The folder whose files alone may call game APIs, as a path relative to the AddOns root. */
export const CLIENT_API_DIR = 'Tauracle/Core/ClientApi/';

const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const named = (api) => [
  { name: api, match: api, re: new RegExp(`(?<![.:]\\s*)(?<!\\w)${escapeRegex(api)}(?!\\w)`) },
  {
    name: api,
    match: `_G.${api}`,
    re: new RegExp(`(?<![\\w.:])_G\\s*\\.\\s*${escapeRegex(api)}(?!\\w)`),
  },
];
/** Matches any line that holds one of the names: a line it misses cannot match a pattern of `named`. */
const anyOf = (apis) => new RegExp(apis.map(escapeRegex).join('|'));
const ACTING = ACTING_APIS.flatMap(named);
const ANY_ACTING = anyOf(ACTING_APIS);
const QUOTED = new Set(ACTING_APIS.flatMap((api) => [api, api.split('.').at(-1)]));
const MEMBER = new RegExp(
  `[.:]\\s*(${[...new Set(ACTING_APIS.map((api) => api.split('.').at(-1)))].map(escapeRegex).join('|')})(?!\\w)`,
  'g',
);

/**
 * Acting names read from any table but the ones ACTING covers, so a local alias of a game table cannot hide a call.
 * A name the file binds to ns.ClientApi is our own wrapper table.
 */
function memberHits(code) {
  const wrappers = new Set([
    'ns.ClientApi',
    ...[...code.matchAll(/(?<![\w.])(\w+)\s*=\s*ns\.ClientApi(?!\w|[ \t]*[.:([])/g)].map(
      (m) => m[1],
    ),
  ]);
  return code.split('\n').flatMap((text, idx) =>
    [...text.matchAll(MEMBER)].flatMap((m) => {
      const table = (/(?:\w+\s*\.\s*)*\w+\s*$/.exec(text.slice(0, m.index))?.[0] ?? '').replace(
        /\s/g,
        '',
      );
      const full = `${table}.${m[1]}`;
      if (
        wrappers.has(table) ||
        (m[0][0] === '.' && ACTING_APIS.includes(full.replace(/^_G\./, '')))
      )
        return [];
      return [{ line: idx + 1, match: full, name: m[1], shape: 'member' }];
    }),
  );
}

export const SETUP_APIS = [
  'CreateMacro',
  'EditMacro',
  'DeleteMacro',
  'PickupMacro',
  'PickupAction',
  'PlaceAction',
  'ClearCursor',
  'SetBinding',
  'SetBindingClick',
  'SetBindingMacro',
  'SetBindingSpell',
  'SaveBindings',
  'SetCVar',
  'C_CVar.SetCVar',
  'GetComboPoints',
  'C_SpellBook.IsSpellKnown',
];
const SETUP = SETUP_APIS.flatMap(named);
const ANY_SETUP = anyOf(SETUP_APIS);

const LUA52 = [
  { name: '//', re: /\/\// },
  { name: 'goto', re: /(?<![\w.:])goto(?!\w)/ },
  { name: '::label::', re: /::\w+::/ },
  { name: 'bitwise operator', re: /&|\||<<|>>|~(?!=)/ },
  { name: 'utf8 library', re: /(?<![\w.:])utf8\./ },
  { name: 'table.unpack', re: /(?<![\w.:])table\.unpack(?!\w)/ },
  { name: 'attribute', re: /<\s*(const|close)\s*>/ },
].map((p) => ({ ...p, match: p.name }));

function stripXmlComments(xml) {
  let out = xml;
  let start = out.indexOf('<!--');
  while (start !== -1) {
    const close = out.indexOf('-->', start + 4);
    const bangClose = out.indexOf('--!>', start + 4);
    const hasBang = bangClose !== -1 && (close === -1 || bangClose < close);
    const end = hasBang ? bangClose : close;
    if (end === -1) {
      out = out.slice(0, start);
      break;
    }
    out = `${out.slice(0, start)}${out.slice(end + (hasBang ? 4 : 3))}`;
    start = out.indexOf('<!--');
  }
  return out;
}

/** Every file a TOC in `addonDir` loads, following XML Script/Include tags; missing files are skipped. */
export function loadedFiles(addonDir) {
  const seen = new Set();
  const out = [];
  const add = (file) => {
    const full = resolve(file);
    if (seen.has(full) || !existsSync(full)) return;
    seen.add(full);
    out.push(full);
    if (full.toLowerCase().endsWith('.xml')) {
      const xml = stripXmlComments(readFileSync(full, 'utf8'));
      for (const m of xml.matchAll(/<(?:Script|Include)\s+file\s*=\s*"([^"]+)"/gi)) {
        add(join(dirname(full), m[1].replaceAll('\\', '/')));
      }
    }
  };
  for (const toc of readdirSync(addonDir)
    .filter((f) => f.toLowerCase().endsWith('.toc'))
    .sort()) {
    for (const raw of readFileSync(join(addonDir, toc), 'utf8').split(/\r?\n/)) {
      const line = raw.trim();
      if (!line || line.startsWith('#')) continue;
      add(join(addonDir, line.replace(/\s*\[.*\]\s*$/, '').replaceAll('\\', '/')));
    }
  }
  return out;
}

/** The source with comments and string contents blanked (line breaks kept), and each string's line and text. */
export function tokenizeLua(src) {
  let code = '';
  const strings = [];
  let i = 0;
  let line = 1;
  const longClose = (at) => {
    const m = /^\[(=*)\[/.exec(src.slice(at));
    return m ? { open: m[0].length, close: `]${m[1]}]` } : null;
  };
  const blank = (s) => s.replace(/[^\n]/g, ' ');
  const lines = (s) => s.split('\n').length - 1;
  while (i < src.length) {
    const c = src[i];
    if (c === '-' && src[i + 1] === '-') {
      const long = longClose(i + 2);
      let end;
      if (long) {
        const close = src.indexOf(long.close, i + 2 + long.open);
        end = close === -1 ? src.length : close + long.close.length;
      } else {
        end = src.indexOf('\n', i);
        if (end === -1) end = src.length;
      }
      code += blank(src.slice(i, end));
      line += lines(src.slice(i, end));
      i = end;
    } else if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < src.length && src[j] !== c && src[j] !== '\n') j += src[j] === '\\' ? 2 : 1;
      strings.push({ line, text: src.slice(i + 1, j) });
      code += c + blank(src.slice(i + 1, j)) + (src[j] === c ? c : '');
      i = src[j] === c ? j + 1 : j;
    } else if (c === '[' && longClose(i)) {
      const long = longClose(i);
      const close = src.indexOf(long.close, i + long.open);
      const end = close === -1 ? src.length : close + long.close.length;
      strings.push({ line, text: src.slice(i + long.open, close === -1 ? src.length : close) });
      code += blank(src.slice(i, end));
      line += lines(src.slice(i, end));
      i = end;
    } else {
      code += c;
      if (c === '\n') line += 1;
      i += 1;
    }
  }
  return { code, strings };
}

function addonDirs(root) {
  return readdirSync(root)
    .map((d) => join(root, d))
    .filter(
      (d) =>
        statSync(d).isDirectory() && readdirSync(d).some((f) => f.toLowerCase().endsWith('.toc')),
    );
}

function scan(root, patterns, { prefilter, quoted } = {}) {
  const hits = [];
  for (const dir of addonDirs(root)) {
    for (const file of loadedFiles(dir).filter((f) => f.toLowerCase().endsWith('.lua'))) {
      const rel = relative(root, file).replaceAll('\\', '/');
      const { code, strings } = tokenizeLua(readFileSync(file, 'utf8'));
      code.split('\n').forEach((text, idx) => {
        if (prefilter && !prefilter.test(text)) return;
        for (const { name, match, re } of patterns) {
          if (re.test(text))
            hits.push({
              file: rel,
              line: idx + 1,
              match,
              name,
              shape: match === name ? 'call' : '_G',
            });
        }
      });
      if (!quoted) continue;
      for (const hit of memberHits(code)) hits.push({ file: rel, ...hit });
      for (const s of strings) {
        if (quoted.has(s.text))
          hits.push({
            file: rel,
            line: s.line,
            match: `"${s.text}"`,
            name: s.text,
            shape: 'quoted',
          });
      }
    }
  }
  return hits.sort(
    (a, b) => a.file.localeCompare(b.file) || a.line - b.line || a.match.localeCompare(b.match),
  );
}

/** Calls or references to any game function that acts for the player, bare, through _G or another table, or by quoted name. */
export const scanActingCalls = (root) =>
  scan(root, ACTING, { prefilter: ANY_ACTING, quoted: QUOTED });

/** The hits AC10 forbids: every acting hit except an allowed automation called bare from its own ClientApi file. */
export const forbiddenActingCalls = (hits) =>
  hits.filter((h) => !(h.shape === 'call' && AUTOMATION[h.name] === h.file));

/** Syntax and libraries that exist only in Lua 5.2 or later; the game runs Lua 5.1. */
export const scanLua52Features = (root) => scan(root, LUA52);

/** Raw calls or references to the macro, bar, binding, CVar and combo-point game functions. */
export const scanSetupCalls = (root) => scan(root, SETUP, { prefilter: ANY_SETUP });
