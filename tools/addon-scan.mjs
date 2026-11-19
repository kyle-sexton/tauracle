// Static checks over the files an addon's TOC actually loads.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';

const actingList = JSON.parse(readFileSync(join(import.meta.dirname, 'acting-apis.json'), 'utf8'));
export const ACTING_APIS = actingList.apis;
/** { call: file }: each acting call the player allowed (AC10) and the one ClientApi file allowed to make it. */
export const AUTOMATION = actingList.automation;
/** The folder whose files alone may call game APIs, as a path relative to the AddOns root. */
export const CLIENT_API_DIR = 'Tauracle/Core/ClientApi/';

const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
// A bare name, and the same name read through _G (`_G.CastSpell`), which the bare look-behind skips.
const named = (api) => [
  { name: api, match: api, re: new RegExp(`(?<![.:]\\s*)(?<!\\w)${escape(api)}(?!\\w)`, 'g') },
  { name: api, match: `_G.${api}`, re: new RegExp(`(?<![\\w.:])_G\\s*\\.\\s*${escape(api)}(?!\\w)`, 'g') },
];
const ACTING = ACTING_APIS.flatMap(named);
// A string holding exactly an acting name, or the member of a dotted one (`_G["CastSpell"]`,
// `C_GossipInfo["SelectOption"]`): stripping hides strings from the patterns above, so they are checked raw.
const QUOTED = new Set(ACTING_APIS.flatMap((api) => [api, api.split('.').at(-1)]));

// Game calls that change macros, bars, bindings or settings, or read combo points: UI setup done only out of combat
// after the player's confirm (AC23), so only the ClientApi files may make them.
export const SETUP_APIS = [
  'CreateMacro', 'EditMacro', 'DeleteMacro', 'PickupMacro', 'PickupAction', 'PlaceAction', 'ClearCursor',
  'SetBinding', 'SetBindingClick', 'SetBindingMacro', 'SetBindingSpell', 'SaveBindings', 'SetCVar', 'C_CVar.SetCVar',
  'GetComboPoints', 'C_SpellBook.IsSpellKnown',
];
const SETUP = SETUP_APIS.flatMap(named);

const LUA52 = [
  { name: '//', re: /\/\//g },
  { name: 'goto', re: /(?<![\w.:])goto(?!\w)/g },
  { name: '::label::', re: /::\w+::/g },
  { name: 'bitwise operator', re: /&|\||<<|>>|~(?!=)/g },
  { name: 'utf8 library', re: /(?<![\w.:])utf8\./g },
  { name: 'table.unpack', re: /(?<![\w.:])table\.unpack(?!\w)/g },
  { name: 'attribute', re: /<\s*(const|close)\s*>/g },
].map((p) => ({ ...p, match: p.name }));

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
      const xml = readFileSync(full, 'utf8').replace(/<!--[\s\S]*?-->/g, '');
      for (const m of xml.matchAll(/<(?:Script|Include)\s+file\s*=\s*"([^"]+)"/gi)) {
        add(join(dirname(full), m[1].replaceAll('\\', '/')));
      }
    }
  };
  for (const toc of readdirSync(addonDir).filter((f) => f.toLowerCase().endsWith('.toc')).sort()) {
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

/** Blanks Lua comments and string contents, keeping line breaks, so patterns see only code. */
export const stripLua = (src) => tokenizeLua(src).code;

function addonDirs(root) {
  return readdirSync(root)
    .map((d) => join(root, d))
    .filter((d) => statSync(d).isDirectory() && readdirSync(d).some((f) => f.toLowerCase().endsWith('.toc')));
}

function scan(root, patterns, quoted) {
  const hits = [];
  for (const dir of addonDirs(root)) {
    for (const file of loadedFiles(dir).filter((f) => f.toLowerCase().endsWith('.lua'))) {
      const rel = relative(root, file).replaceAll('\\', '/');
      const { code, strings } = tokenizeLua(readFileSync(file, 'utf8'));
      code.split('\n').forEach((text, idx) => {
        for (const { name, match, re } of patterns) {
          re.lastIndex = 0;
          if (re.test(text)) hits.push({ file: rel, line: idx + 1, match, name, shape: match === name ? 'call' : '_G' });
        }
      });
      if (!quoted) continue;
      for (const s of strings) {
        if (quoted.has(s.text)) hits.push({ file: rel, line: s.line, match: `"${s.text}"`, name: s.text, shape: 'quoted' });
      }
    }
  }
  return hits.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line || a.match.localeCompare(b.match));
}

/** Calls or references to any game function that acts for the player, bare, through _G, or by quoted name. */
export const scanActingCalls = (root) => scan(root, ACTING, QUOTED);

/** The hits AC10 forbids: every acting hit except an allowed automation called bare from its own ClientApi file. */
export const forbiddenActingCalls = (hits) => hits.filter((h) => !(h.shape === 'call' && AUTOMATION[h.name] === h.file));

/** Syntax and libraries that exist only in Lua 5.2 or later; the game runs Lua 5.1. */
export const scanLua52Features = (root) => scan(root, LUA52);

/** Raw calls or references to the macro, bar, binding, CVar and combo-point game functions. */
export const scanSetupCalls = (root) => scan(root, SETUP);
