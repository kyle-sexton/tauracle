import { existsSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig } from "./config.mjs";
import { readGlobals } from "./lua.mjs";
import { printLine } from "./print.mjs";

/** [{ character, file }]: every <wtf>/Account/<account>/<realm>/<Character-Realm>/SavedVariables/Tauracle.lua. */
export function savePaths(wtfDir) {
  const accounts = join(wtfDir, "Account");
  if (!existsSync(accounts)) return [];
  const out = [];
  for (const account of readdirSync(accounts)) {
    for (const realm of safeDirs(join(accounts, account))) {
      for (const folder of safeDirs(join(accounts, account, realm))) {
        const file = join(accounts, account, realm, folder, "SavedVariables", "Tauracle.lua");
        if (existsSync(file)) out.push({ character: folder.split("-")[0], file });
      }
    }
  }
  return out;
}

/** Path of the character's Tauracle.lua save, or null. */
export function savePath(wtfDir, character) {
  return (
    savePaths(wtfDir).find((s) => s.character.toLowerCase() === character.toLowerCase())?.file ??
    null
  );
}

/** The save file `find` (savePath or a like function) gives for the character; throws when there is none. */
export function requireSavePath(wtfDir, character, find = savePath) {
  const file = find(wtfDir, character);
  if (!file)
    throw new Error(
      `no Tauracle save file for ${character} under ${wtfDir}: log in with Tauracle enabled, then /reload`,
    );
  return file;
}

/** RestedXP's tracking table from the RXPGuides.lua beside a character's save, or null without that file. */
export async function readTracking(saveFile) {
  const file = join(dirname(saveFile), "RXPGuides.lua");
  if (!existsSync(file)) return null;
  return (await readGlobals(readFileSync(file, "utf8"), ["RXPCTrackingData"])).RXPCTrackingData;
}

/** The Journal entries in one save file, oldest first. */
export async function readJournalFile(file) {
  const { TauracleJournal } = await readGlobals(readFileSync(file, "utf8"), ["TauracleJournal"]);
  return TauracleJournal?.entries ?? [];
}

function safeDirs(dir) {
  try {
    return readdirSync(dir, { withFileTypes: true })
      .filter((d) => d.isDirectory())
      .map((d) => d.name);
  } catch {
    return [];
  }
}

/** The character's Journal entries, oldest first, optionally only those of one kind. */
export async function readJournal(wtfDir, character, { kind } = {}) {
  const file = requireSavePath(wtfDir, character);
  const entries = await readJournalFile(file);
  return kind ? entries.filter((e) => e.kind === kind) : entries;
}

/** The last boot trace saved for the character (TauracleCharacter.boot) and the boot count. */
export async function readBoot(wtfDir, character) {
  const file = requireSavePath(wtfDir, character);
  const { TauracleCharacter } = await readGlobals(readFileSync(file, "utf8"), [
    "TauracleCharacter",
  ]);
  return { boots: TauracleCharacter?.boots ?? 0, steps: TauracleCharacter?.boot ?? [] };
}

/** A header line, then one step per line. */
export function formatBoot({ boots, steps }) {
  if (!steps.length) return ["no boot trace saved: Tauracle code never reached its first frame"];
  return [`boots=${boots} steps=${steps.length}`, ...steps];
}

function flatten(value, prefix, out) {
  if (value && typeof value === "object" && !Array.isArray(value)) {
    for (const [k, v] of Object.entries(value)) flatten(v, prefix ? `${prefix}.${k}` : k, out);
  } else {
    out.push(`${prefix}=${Array.isArray(value) ? `[${value.length}]` : value}`);
  }
  return out;
}

/** One line: kind, subject, then data as sorted key=value pairs. */
export function formatEntry(entry) {
  return [entry.kind, entry.subject, ...flatten(entry.data ?? {}, "", []).sort()].join(" ");
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      character: { type: "string" },
      kind: { type: "string" },
      last: { type: "boolean" },
      boot: { type: "boolean" },
    },
  });
  if (!values.character) throw new Error("--character is required");
  if (values.boot) {
    const boot = await readBoot(join(loadConfig().wowRoot, "WTF"), values.character);
    for (const line of formatBoot(boot)) printLine(line);
    process.exit(boot.steps.length ? 0 : 1);
  }
  const entries = await readJournal(join(loadConfig().wowRoot, "WTF"), values.character, values);
  const shown = values.last ? entries.slice(-1) : entries;
  for (const e of shown) printLine(formatEntry(e));
  process.exitCode = shown.length ? 0 : 1;
}
