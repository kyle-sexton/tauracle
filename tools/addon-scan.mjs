import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";

import luaparse from "luaparse";

import { stripHtmlComments } from "./guide-text.mjs";

const actingList = JSON.parse(readFileSync(join(import.meta.dirname, "acting-apis.json"), "utf8"));
export const ACTING_APIS = actingList.apis;
export const AUTOMATION = actingList.automation;
export const CLIENT_API_DIR = "Tauracle/Core/ClientApi/";

const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const named = (api) => [
  {
    name: api,
    match: api,
    re: new RegExp(`(?<![.:]\\s*)(?<!\\w)${escapeRegex(api)}(?!\\w)`, "g"),
  },
  {
    name: api,
    match: `_G.${api}`,
    re: new RegExp(`(?<![\\w.:])_G\\s*\\.\\s*${escapeRegex(api)}(?!\\w)`, "g"),
  },
];
const ACTING = ACTING_APIS.flatMap(named);
const QUOTED = new Set(ACTING_APIS.flatMap((api) => [api, api.split(".").at(-1)]));
const MEMBER = new RegExp(
  `[.:]\\s*(${[...new Set(ACTING_APIS.map((api) => api.split(".").at(-1)))].map(escapeRegex).join("|")})(?!\\w)`,
  "g",
);

function memberHits(code) {
  const wrappers = new Set([
    "ns.ClientApi",
    ...[...code.matchAll(/(?<![\w.])(\w+)\s*=\s*ns\.ClientApi(?!\w|[ \t]*[.:([])/g)].map(
      (m) => m[1],
    ),
  ]);
  return code.split("\n").flatMap((text, idx) =>
    [...text.matchAll(MEMBER)].flatMap((m) => {
      const table = (/(?:\w+\s*\.\s*)*\w+\s*$/.exec(text.slice(0, m.index))?.[0] ?? "").replace(
        /\s/g,
        "",
      );
      const full = `${table}.${m[1]}`;
      if (
        wrappers.has(table) ||
        (m[0][0] === "." && ACTING_APIS.includes(full.replace(/^_G\./, "")))
      )
        return [];
      return [{ line: idx + 1, match: full, name: m[1], shape: "member" }];
    }),
  );
}

export const SETUP_APIS = [
  "CreateMacro",
  "EditMacro",
  "DeleteMacro",
  "PickupMacro",
  "PickupAction",
  "PlaceAction",
  "ClearCursor",
  "SetBinding",
  "SetBindingClick",
  "SetBindingMacro",
  "SetBindingSpell",
  "SaveBindings",
  "SetCVar",
  "C_CVar.SetCVar",
  "GetComboPoints",
  "C_SpellBook.IsSpellKnown",
];
const SETUP = SETUP_APIS.flatMap(named);

const LUA52 = [
  { name: "//", re: /\/\//g },
  { name: "goto", re: /(?<![\w.:])goto(?!\w)/g },
  { name: "::label::", re: /::\w+::/g },
  { name: "bitwise operator", re: /&|\||<<|>>|~(?!=)/g },
  { name: "utf8 library", re: /(?<![\w.:])utf8\./g },
  { name: "table.unpack", re: /(?<![\w.:])table\.unpack(?!\w)/g },
  { name: "attribute", re: /<\s*(const|close)\s*>/g },
].map((p) => ({ ...p, match: p.name }));

export function loadedFiles(addonDir) {
  const seen = new Set();
  const out = [];
  const add = (file) => {
    const full = resolve(file);
    if (seen.has(full) || !existsSync(full)) return;
    seen.add(full);
    out.push(full);
    if (full.toLowerCase().endsWith(".xml")) {
      const xml = stripHtmlComments(readFileSync(full, "utf8"));
      for (const m of xml.matchAll(/<(?:Script|Include)\s+file\s*=\s*"([^"]+)"/gi)) {
        add(join(dirname(full), m[1].replaceAll("\\", "/")));
      }
    }
  };
  for (const toc of readdirSync(addonDir)
    .filter((f) => f.toLowerCase().endsWith(".toc"))
    .sort()) {
    for (const raw of readFileSync(join(addonDir, toc), "utf8").split(/\r?\n/)) {
      const line = raw.trim();
      if (!line || line.startsWith("#")) continue;
      add(join(addonDir, line.replace(/\s*\[.*\]\s*$/, "").replaceAll("\\", "/")));
    }
  }
  return out;
}

const blankNonNewlines = (s) => s.replace(/[^\n]/g, " ");
const countNewlines = (s) => s.split("\n").length - 1;

function matchLongBracket(src, at) {
  const m = /^\[(=*)\[/.exec(src.slice(at));
  return m ? { open: m[0].length, close: `]${m[1]}]` } : null;
}

function consumeLuaComment(src, i) {
  const long = matchLongBracket(src, i + 2);
  let end;
  if (long) {
    const close = src.indexOf(long.close, i + 2 + long.open);
    end = close === -1 ? src.length : close + long.close.length;
  } else {
    const nl = src.indexOf("\n", i);
    end = nl === -1 ? src.length : nl;
  }
  const slice = src.slice(i, end);
  return { text: blankNonNewlines(slice), linesAdded: countNewlines(slice), next: end };
}

function consumeQuotedString(src, i, line, strings) {
  const quote = src[i];
  let j = i + 1;
  while (j < src.length && src[j] !== quote && src[j] !== "\n") j += src[j] === "\\" ? 2 : 1;
  strings.push({ line, text: src.slice(i + 1, j) });
  const closed = src[j] === quote;
  return {
    text: quote + blankNonNewlines(src.slice(i + 1, j)) + (closed ? quote : ""),
    next: closed ? j + 1 : j,
  };
}

function consumeLongString(src, i, line, long, strings) {
  const close = src.indexOf(long.close, i + long.open);
  const end = close === -1 ? src.length : close + long.close.length;
  strings.push({ line, text: src.slice(i + long.open, close === -1 ? src.length : close) });
  const slice = src.slice(i, end);
  return { text: blankNonNewlines(slice), linesAdded: countNewlines(slice), next: end };
}

function tokenizeLua(src) {
  let code = "";
  const strings = [];
  let i = 0;
  let line = 1;
  while (i < src.length) {
    const c = src[i];
    if (c === "-" && src[i + 1] === "-") {
      const part = consumeLuaComment(src, i);
      code += part.text;
      line += part.linesAdded;
      i = part.next;
    } else if (c === '"' || c === "'") {
      const part = consumeQuotedString(src, i, line, strings);
      code += part.text;
      i = part.next;
    } else if (c === "[" && matchLongBracket(src, i)) {
      const part = consumeLongString(src, i, line, matchLongBracket(src, i), strings);
      code += part.text;
      line += part.linesAdded;
      i = part.next;
    } else {
      code += c;
      if (c === "\n") line += 1;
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
        statSync(d).isDirectory() && readdirSync(d).some((f) => f.toLowerCase().endsWith(".toc")),
    );
}

function scanLuaFile(file, rel, patterns, quoted) {
  const hits = [];
  const { code, strings } = tokenizeLua(readFileSync(file, "utf8"));
  const lines = code.split("\n");
  for (let idx = 0; idx < lines.length; idx++) {
    for (const { name, match, re } of patterns) {
      re.lastIndex = 0;
      if (re.test(lines[idx]))
        hits.push({ file: rel, line: idx + 1, match, name, shape: match === name ? "call" : "_G" });
    }
  }
  if (!quoted) return hits;
  for (const hit of memberHits(code)) hits.push({ file: rel, ...hit });
  for (const s of strings) {
    if (quoted.has(s.text))
      hits.push({ file: rel, line: s.line, match: `"${s.text}"`, name: s.text, shape: "quoted" });
  }
  return hits;
}

function scan(root, patterns, quoted) {
  const hits = [];
  for (const dir of addonDirs(root)) {
    for (const file of loadedFiles(dir).filter((f) => f.toLowerCase().endsWith(".lua"))) {
      const rel = relative(root, file).replaceAll("\\", "/");
      hits.push(...scanLuaFile(file, rel, patterns, quoted));
    }
  }
  return hits.sort(
    (a, b) => a.file.localeCompare(b.file) || a.line - b.line || a.match.localeCompare(b.match),
  );
}

export const scanActingCalls = (root) => scan(root, ACTING, QUOTED);

export const forbiddenActingCalls = (hits) =>
  hits.filter((h) => !(h.shape === "call" && AUTOMATION[h.name] === h.file));

export const scanLua52Features = (root) => scan(root, LUA52);

export const scanSetupCalls = (root) => scan(root, SETUP);

const LUA_AND_TEST_NAMES = new Set([
  "bit.band",
  "table.unpack",
  "describe",
  "expect",
  "it",
  "__fixture",
]);

function gameFunctions() {
  const definitions = readFileSync(join(import.meta.dirname, "..", "selene-std.yaml"), "utf8");
  const names = [...definitions.matchAll(/^ {2}([\w.]+): .*\bargs:/gm)]
    .map((m) => m[1])
    .filter((name) => !LUA_AND_TEST_NAMES.has(name));
  if (!names.includes("UnitName")) throw new Error("Restore the game functions in selene-std.yaml");
  return new Set([...names, "GetItemInfo", "GetSpellInfo"]);
}

const CLIENT_FIX =
  "Move the game call to Core/ClientApi/<Area>.lua and use its ns.ClientApi wrapper.";
const PORT_FIX =
  "Read through ns.Sources:Ask or ns.Sources:Answers and keep the data access in Sources/<source>/.";

function sourceBypass(name, tail) {
  if (/^ns\.SourceAdapters\b/.test(name)) return true;
  if (/^ns\.Sources\.byId\b/.test(name)) return !/^\s*\[\w+\]\s*then\b/.test(tail);
  return name.endsWith(".Global") && /^\s*\(\s*["'](TauracleData|TauracleQuestieDB)["']/.test(tail);
}

function luaReads(src) {
  const names = [];
  const members = new Map();
  luaparse.parse(src, {
    luaVersion: "5.1",
    scope: true,
    locations: true,
    ranges: true,
    comments: false,
    onCreateNode(node) {
      if (node.type === "Identifier") names.push(node);
      if (node.type === "MemberExpression") members.set(node.base, [node.identifier.name, node]);
      if (node.type === "IndexExpression" && node.index.type === "StringLiteral") {
        members.set(node.base, [node.index.raw.slice(1, -1), node]);
      }
    },
  });
  return names
    .filter((root) => root.isLocal !== undefined)
    .map((root) => {
      let name = root.name;
      let end = root;
      while (members.has(end)) {
        const [key, next] = members.get(end);
        name += `.${key}`;
        end = next;
      }
      return { name, root, tail: src.slice(end.range[1]) };
    });
}

function boundaryFix({ name, root, tail }, feature, globals) {
  if (!root.isLocal) {
    const global = name.replace(/^_G\./, "");
    if (globals.has(global) || /^C_\w+\b/.test(global)) return CLIENT_FIX;
    if (feature && /^(TauracleData|TauracleQuestieDB)\b/.test(global)) return PORT_FIX;
  }
  if (!feature) return null;
  if (/^ns\.SettingsAdapters\b/.test(name))
    return "Use ns.Settings:Get instead of the settings adapter.";
  return sourceBypass(name, tail) ? PORT_FIX : null;
}

function boundaryErrors(file, src, globals) {
  if (file.startsWith(CLIENT_API_DIR) || /^Tauracle\/(Vendor|Generated)\//.test(file)) return [];
  const feature = file.startsWith("Tauracle/Features/");
  const errors = [];
  for (const read of luaReads(src)) {
    const fix = boundaryFix(read, feature, globals);
    if (fix) errors.push(`${file}:${read.root.loc.start.line}: ${read.name}. ${fix}`);
  }
  return errors;
}

if (import.meta.main) {
  const root = resolve(process.argv[2] ?? join(import.meta.dirname, "..", "addon"));
  const globals = gameFunctions();
  const files = addonDirs(root)
    .flatMap(loadedFiles)
    .filter((file) => file.toLowerCase().endsWith(".lua"));
  if (!files.length) throw new Error("Check the addon root and TOC. No Lua files were loaded.");
  const errors = files.flatMap((file) =>
    boundaryErrors(relative(root, file).replaceAll("\\", "/"), readFileSync(file, "utf8"), globals),
  );
  if (errors.length) {
    process.stderr.write(`${errors.join("\n")}\n`);
    process.exitCode = 1;
  } else {
    process.stdout.write(`Checked ${files.length} Lua files for game calls and source access.\n`);
  }
}
