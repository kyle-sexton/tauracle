import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { addonRoot, loadConfig, repoRoot } from "./config.mjs";
import { readGlobals } from "./lua.mjs";
import { printLine } from "./print.mjs";
import { tableLiteral } from "./vendor.mjs";

const DOWNLOADED = join(
  repoRoot,
  ".work",
  "tauracle",
  "nextstep",
  "download",
  "extracted",
  "QuestRoute",
);
export const OUT = join(addonRoot, "Tauracle", "Sources", "NextStep", "Data.lua");

function commentEndIndex(src, i) {
  const long = /^--\[(=*)\[/.exec(src.slice(i));
  const end = long ? src.indexOf(`]${long[1]}]`, i) : src.indexOf("\n", i);
  if (end === -1) return -1;
  return long ? end + long[1].length + 1 : end - 1;
}

function readQuotedSegment(src, start) {
  const quote = src[start];
  let out = quote;
  let i = start + 1;
  while (i < src.length) {
    const c = src[i];
    out += c;
    if (c === "\\") {
      out += src[++i] ?? "";
    } else if (c === quote || c === "\n") {
      return { text: out, next: i };
    }
    i++;
  }
  return { text: out, next: src.length - 1 };
}

export function stripComments(src) {
  let out = "";
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (c === '"' || c === "'") {
      const seg = readQuotedSegment(src, i);
      out += seg.text;
      i = seg.next;
    } else if (c === "-" && src[i + 1] === "-") {
      const end = commentEndIndex(src, i);
      if (end === -1) break;
      i = end;
    } else {
      out += c;
    }
  }
  return out;
}

async function literals(src, names, file) {
  const code = stripComments(src);
  const parts = names.map((name, i) => {
    const text = tableLiteral(code, name);
    if (!text) throw new Error(`Next Step ${file} has no ${name} table; update tools/nextstep.mjs`);
    if (text.includes("]==]")) throw new Error(`Next Step ${file} ${name} holds ]==]`);
    return `__v${i} = assert(load([==[return ${text}]==], "=${file}", "t", {}))()`;
  });
  const values = await readGlobals(
    parts.join("\n"),
    names.map((_, i) => `__v${i}`),
  );
  return names.map((_, i) => values[`__v${i}`]);
}

const placed = (s) =>
  s && typeof s.x === "number" && typeof s.y === "number" && s.inst !== undefined;

function collectSpots(learned) {
  const spots = {};
  let dropped = 0;
  for (const [key, s] of Object.entries(learned ?? {})) {
    if (!/^\d+:o\d+$/.test(key) || !placed(s)) {
      dropped++;
      continue;
    }
    spots[key] = {
      x: s.x,
      y: s.y,
      inst: s.inst,
      ...(s.zone === undefined ? {} : { zone: s.zone }),
      ...(s.sub ? { sub: s.sub } : {}),
    };
  }
  return { spots, dropped };
}

function collectEntrances(entrances) {
  const caves = {};
  for (const [name, list] of Object.entries(entrances ?? {})) {
    const points = (Array.isArray(list) ? list : [])
      .filter(placed)
      .map((p) => ({ x: p.x, y: p.y, inst: p.inst }));
    if (points.length) caves[name] = points;
  }
  return caves;
}

export async function readNextStep(dir) {
  const toc = readFileSync(join(dir, "QuestRoute.toc"), "utf8");
  const version = /^## Version:\s*(\S+)/m.exec(toc)?.[1] ?? "unknown";
  const [learned, entrances, notes] = await literals(
    readFileSync(join(dir, "Learned.lua"), "utf8"),
    ["ns.LearnedShipped", "ns.EntrancesShipped", "ns.NotesShipped"],
    "Learned.lua",
  );
  const [ports, crossings] = await literals(
    readFileSync(join(dir, "Travel.lua"), "utf8"),
    ["Travel.PORTS", "Travel.CROSSINGS"],
    "Travel.lua",
  );
  const { spots, dropped } = collectSpots(learned);
  return {
    version,
    spots,
    entrances: collectEntrances(entrances),
    notes: notes ?? {},
    ports: ports ?? [],
    crossings: crossings ?? [],
    dropped,
  };
}

const naturalKey = (a, b) => a.localeCompare(b, "en", { numeric: true });
const luaString = (text) => {
  const quoted = JSON.stringify(text);
  if (text.split('"').length <= text.split("'").length) return quoted;
  return `'${quoted.slice(1, -1).replaceAll('\\"', '"').replaceAll("'", "\\'")}'`;
};
const fieldHead = (k) => `${/^[A-Za-z_]\w*$/.test(k) ? k : `[${luaString(k)}]`} = `;
const fields = (table, literal) =>
  Object.keys(table)
    .sort(naturalKey)
    .map((k) => literal(fieldHead(k), table[k]));
const inline = (head, v) => {
  if (!v || typeof v !== "object")
    return `${head}${typeof v === "string" ? luaString(v) : String(v)}`;
  const entries = Array.isArray(v) ? v.map((x) => inline("", x)) : fields(v, inline);
  return `${head}${entries.length ? `{ ${entries.join(", ")} }` : "{}"}`;
};
const onePerLine = (entries, indent) =>
  entries.length
    ? ["{", ...entries.map((entry) => `${indent}  ${entry},`), `${indent}}`].join("\n")
    : "{}";
const STYLUA_COLUMN_WIDTH = 120;
const row = (indent) => (head, v) => {
  const line = inline(head, v);
  const fits = Buffer.byteLength(`${indent}${line},`) <= STYLUA_COLUMN_WIDTH;
  if (fits || !v || typeof v !== "object") return line;
  const deeper = row(`${indent}  `);
  const entries = Array.isArray(v) ? v.map((x) => deeper("", x)) : fields(v, deeper);
  return `${head}${onePerLine(entries, indent)}`;
};
const keyed = (table, literal) =>
  onePerLine(
    Object.keys(table)
      .sort(naturalKey)
      .map((k) => literal(`[${luaString(k)}] = `, table[k])),
    "  ",
  );

export function seedLua(seed) {
  return [
    `-- Generated by tools/nextstep.mjs from Next Step ${seed.version} by Seratur (Learned.lua, Travel.lua), reused under`,
    "-- the author's grant (THIRD-PARTY.txt). Do not edit; re-run the tool. Spots and cave entrances are world yards",
    "-- with their instance; docks and crossings are zone map percent on Questie area ids.",
    "local _, ns = ...",
    "ns.NextStepSeed = {",
    `  version = ${luaString(seed.version)},`,
    `  spots = ${keyed(seed.spots, row("    "))},`,
    `  entrances = ${keyed(
      seed.entrances,
      (head, points) =>
        `${head}${onePerLine(
          points.map((point) => row("      ")("", point)),
          "    ",
        )}`,
    )},`,
    `  notes = ${keyed(seed.notes, row("    "))},`,
    `  ports = ${onePerLine(
      seed.ports.map((port) => onePerLine(fields(port, row("      ")), "    ")),
      "  ",
    )},`,
    `  crossings = ${onePerLine(
      seed.crossings.map((crossing) => row("    ")("", crossing)),
      "  ",
    )},`,
    "}",
    'ns.Boot:Step("Sources\\\\NextStep\\\\Data.lua")',
    "",
  ].join("\n");
}

function sourceDir(args) {
  const at = args.indexOf("--from");
  if (at !== -1) return args[at + 1];
  try {
    const installed = join(loadConfig().wowRoot, "Interface", "AddOns", "QuestRoute");
    if (existsSync(join(installed, "Learned.lua"))) return installed;
  } catch {}
  return DOWNLOADED;
}

if (import.meta.main) {
  const dir = sourceDir(process.argv.slice(2));
  if (!existsSync(join(dir, "Learned.lua"))) throw new Error(`no Next Step Learned.lua in ${dir}`);
  const seed = await readNextStep(dir);
  mkdirSync(join(OUT, ".."), { recursive: true });
  writeFileSync(OUT, seedLua(seed));
  const byInst = {};
  for (const s of Object.values(seed.spots)) byInst[s.inst] = (byInst[s.inst] ?? 0) + 1;
  printLine(
    `nextstep ${seed.version} spots=${Object.keys(seed.spots).length} dropped=${seed.dropped} caves=${Object.keys(seed.entrances).length}` +
      ` notes=${Object.keys(seed.notes).length} docks=${seed.ports.length} crossings=${seed.crossings.length}` +
      ` byInstance=${Object.entries(byInst)
        .map(([k, n]) => `${k}:${n}`)
        .join(",")}`,
  );
}
