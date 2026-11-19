// Static checks over the files an addon's TOC actually loads.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';

const actingList = JSON.parse(readFileSync(join(import.meta.dirname, 'acting-apis.json'), 'utf8'));
const actingApis = actingList.apis;
/** The acting calls the player chose to allow (quest automation), from Core/ClientApi.lua only. */
export const AUTOMATION_APIS = actingList.automation;

const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const named = (api) => ({ name: api, re: new RegExp(`(?<![\\w.:])${escape(api)}(?!\\w)`, 'g') });
const ACTING = actingApis.map(named);

// Game calls that change macros, bars, bindings or settings, or read combo points: UI setup done only out of combat
// after the player's confirm (AC23), so only Core/ClientApi.lua may make them.
export const SETUP_APIS = [
  'CreateMacro', 'EditMacro', 'DeleteMacro', 'PickupMacro', 'PickupAction', 'PlaceAction', 'ClearCursor',
  'SetBinding', 'SetBindingClick', 'SetBindingMacro', 'SetBindingSpell', 'SaveBindings', 'SetCVar', 'C_CVar.SetCVar',
  'GetComboPoints', 'C_SpellBook.IsSpellKnown',
];
const SETUP = SETUP_APIS.map(named);

const LUA52 = [
  { name: '//', re: /\/\//g },
  { name: 'goto', re: /(?<![\w.:])goto(?!\w)/g },
  { name: '::label::', re: /::\w+::/g },
  { name: 'bitwise operator', re: /&|\||<<|>>|~(?!=)/g },
  { name: 'utf8 library', re: /(?<![\w.:])utf8\./g },
  { name: 'table.unpack', re: /(?<![\w.:])table\.unpack(?!\w)/g },
  { name: 'attribute', re: /<\s*(const|close)\s*>/g },
];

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

/** Blanks Lua comments and string contents, keeping line breaks, so patterns see only code. */
export function stripLua(src) {
  let out = '';
  let i = 0;
  const longClose = (at) => {
    const m = /^\[(=*)\[/.exec(src.slice(at));
    return m ? { open: m[0].length, close: `]${m[1]}]` } : null;
  };
  const blank = (s) => s.replace(/[^\n]/g, ' ');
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
      out += blank(src.slice(i, end));
      i = end;
    } else if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < src.length && src[j] !== c && src[j] !== '\n') j += src[j] === '\\' ? 2 : 1;
      out += c + blank(src.slice(i + 1, j)) + (src[j] === c ? c : '');
      i = src[j] === c ? j + 1 : j;
    } else if (c === '[' && longClose(i)) {
      const long = longClose(i);
      const close = src.indexOf(long.close, i + long.open);
      const end = close === -1 ? src.length : close + long.close.length;
      out += blank(src.slice(i, end));
      i = end;
    } else {
      out += c;
      i += 1;
    }
  }
  return out;
}

function addonDirs(root) {
  return readdirSync(root)
    .map((d) => join(root, d))
    .filter((d) => statSync(d).isDirectory() && readdirSync(d).some((f) => f.toLowerCase().endsWith('.toc')));
}

function scan(root, patterns) {
  const hits = [];
  for (const dir of addonDirs(root)) {
    for (const file of loadedFiles(dir).filter((f) => f.toLowerCase().endsWith('.lua'))) {
      const lines = stripLua(readFileSync(file, 'utf8')).split('\n');
      lines.forEach((text, idx) => {
        for (const { name, re } of patterns) {
          re.lastIndex = 0;
          if (re.test(text)) hits.push({ file: relative(root, file).replaceAll('\\', '/'), line: idx + 1, match: name });
        }
      });
    }
  }
  return hits.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
}

/** Calls or references to any game function that acts for the player. */
export const scanActingCalls = (root) => scan(root, ACTING);

/** Syntax and libraries that exist only in Lua 5.2 or later; the game runs Lua 5.1. */
export const scanLua52Features = (root) => scan(root, LUA52);

/** Raw calls or references to the macro, bar, binding, CVar and combo-point game functions. */
export const scanSetupCalls = (root) => scan(root, SETUP);
