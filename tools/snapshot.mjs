// Turns /taur dump quests entries from the Journal into test fixtures: tests/fixtures/questiedb/<uiMapId>.json.
// Usage: node tools/snapshot.mjs --character Turok
//        node tools/snapshot.mjs --all [--out <folder>]   (game closed: /taur dump quests all into REFERENCE_DIR,
//          then acknowledges it so the addon clears it)
//        node tools/snapshot.mjs --strip-counts   (drops the objective `count` older dumps carry from data/quests)
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, loadConfig, refuseWhileGameRuns, repoRoot } from "./config.mjs";
import { readJournal } from "./journal.mjs";
import { readGlobals } from "./lua.mjs";
import { byCodeUnit } from "./order.mjs";
import { printLine } from "./print.mjs";
import { questieVersion, SOURCE_FILES, TAURACLE_FILES } from "./questie.mjs";

/** Writes the newest dump per map into `outDir`; returns the file names written. */
export function writeSnapshots(dumpEntries, outDir) {
  const byMap = new Map();
  for (const e of dumpEntries) byMap.set(e.data.uiMapId, e.data.rows);
  mkdirSync(outDir, { recursive: true });
  const written = [];
  for (const [uiMapId, rows] of byMap) {
    const name = `${uiMapId}.json`;
    writeFileSync(join(outDir, name), `${JSON.stringify(rows, null, 2)}\n`);
    written.push(name);
  }
  return written.sort(byCodeUnit);
}

/** <wtf>/Account/<account>/SavedVariables/Tauracle.lua (the account-wide save, TauracleDump), or null. */
export function accountSavePath(wtfDir) {
  const accounts = join(wtfDir, "Account");
  if (!existsSync(accounts)) return null;
  for (const account of readdirSync(accounts)) {
    const file = join(accounts, account, "SavedVariables", "Tauracle.lua");
    if (existsSync(file)) return file;
  }
  return null;
}

export async function readDump(file) {
  const { TauracleDump } = await readGlobals(readFileSync(file, "utf8"), ["TauracleDump"]);
  return TauracleDump;
}

/**
 * One data/quests map with `count` removed from every quest objective, and how many it removed. QuestieDB stores no
 * required amount; a `count` in a dump is the objective's map icon.
 */
export function stripObjectiveCounts(map) {
  let stripped = 0;
  const quests = (map.quests ?? []).map((q) => {
    if (!(q.objectives ?? []).some((o) => Object.hasOwn(o, "count"))) return q;
    const objectives = q.objectives.map((o) => {
      if (!Object.hasOwn(o, "count")) return o;
      stripped += 1;
      const { count, ...rest } = o;
      return rest;
    });
    return { ...q, objectives };
  });
  return { map: stripped ? { ...map, quests } : map, stripped };
}

/** Rewrites each <uiMapId>.json in `dir` that holds an objective count, without it: { files, changed, stripped }. */
export function stripQuestDataCounts(dir) {
  if (!existsSync(dir)) return { files: 0, changed: [], stripped: 0 };
  const files = readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10));
  const changed = [];
  let stripped = 0;
  for (const name of files) {
    const file = join(dir, name);
    const result = stripObjectiveCounts(JSON.parse(readFileSync(file, "utf8")));
    if (!result.stripped) continue;
    writeFileSync(`${file}.tmp`, `${JSON.stringify(result.map)}\n`);
    renameSync(`${file}.tmp`, file);
    changed.push(name);
    stripped += result.stripped;
  }
  return { files: files.length, changed, stripped };
}

export function questRows(dump) {
  return Object.entries(dump.maps ?? {}).map(([uiMapId, entry]) => {
    const id = Number(uiMapId);
    const quests = (entry.quests ?? []).map((q) => dump.quests[q]).filter(Boolean);
    const npcs = (entry.npcs ?? [])
      .map((n) => dump.npcs[n])
      .filter(Boolean)
      .map((n) => ({ ...n, points: (n.points ?? []).filter((p) => p.uiMapId === id) }));
    const objects = entry.objects && {
      objects: entry.objects
        .map((o) => dump.objects?.[o])
        .filter(Boolean)
        .map((o) => ({ ...o, points: o.points.filter((p) => p.uiMapId === id) })),
    };
    return stripObjectiveCounts({ uiMapId: id, quests, npcs, ...objects }).map;
  });
}

/**
 * data/quests/<uiMapId>.json per dumped map: { uiMapId, quests, npcs }, each NPC with only its points on that map.
 * A file whose content is unchanged is left untouched; `prune` removes the other <uiMapId>.json files of `outDir`.
 * Returns the file names of the dump. Refuses a dump that has not finished.
 */
export function writeQuestData(dump, outDir, { prune = false } = {}) {
  if (dump?.state !== "done")
    throw new Error(
      `the quest dump is not finished (state=${dump?.state}): wait for "Tauracle: dump done", then /reload`,
    );
  mkdirSync(outDir, { recursive: true });
  const written = [];
  for (const map of questRows(dump)) {
    const name = `${map.uiMapId}.json`;
    const file = join(outDir, name);
    const text = `${JSON.stringify(map)}\n`;
    if (!existsSync(file) || readFileSync(file, "utf8") !== text) {
      writeFileSync(`${file}.tmp`, text);
      renameSync(`${file}.tmp`, file);
    }
    written.push(name);
  }
  if (prune)
    for (const name of readdirSync(outDir).filter(
      (f) => /^\d+\.json$/.test(f) && !written.includes(f),
    ))
      rmSync(join(outDir, name));
  return written.sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10));
}

/**
 * Where --all writes the in-game dump, beside the Generated/Plan.lua and Tauracle_Data zone table the game loaded: the
 * reference tests/questie-headless.test.mjs compares node tools/questie.mjs against.
 */
export const REFERENCE_DIR = join(repoRoot, ".work", "questie-dump-reference");

/**
 * Copies the aggregated quest data, the zone table and the adapter files the game loaded beside an in-game dump in
 * `dir`, and records the QuestieDB version it ran in `questiedb.txt`; returns the copies.
 */
export function copyDumpInputs(dir, root = addonRoot, questieVersion = null) {
  const copied = [];
  const plan = join(root, "Tauracle", "Generated", "Plan.lua");
  if (existsSync(plan)) copied.push(copyInto(plan, join(dir, "Plan.lua")));
  for (const file of ["Begin.lua", "Zones.lua", "End.lua"]) {
    const from = join(root, "Tauracle_Data", file);
    if (existsSync(from)) copied.push(copyInto(from, join(dir, "Tauracle_Data", file)));
  }
  for (const file of [...TAURACLE_FILES, ...SOURCE_FILES])
    copied.push(copyInto(join(root, "Tauracle", file), join(dir, "Tauracle", file)));
  if (questieVersion) {
    writeFileSync(join(dir, "questiedb.txt"), `${questieVersion}\n`);
    copied.push(join(dir, "questiedb.txt"));
  }
  return copied;
}

function copyInto(from, to) {
  mkdirSync(join(to, ".."), { recursive: true });
  copyFileSync(from, to);
  return to;
}

/** Replaces the dump in the save file, and nothing else there, with an acknowledgement; the addon clears it at the next login. */
export function acknowledgeDump(file) {
  const save = readFileSync(file, "utf8");
  const dump = /^TauracleDump = \{[\s\S]*?^\}(?=\r?$)/m;
  if (!dump.test(save)) throw new Error(`no TauracleDump table in ${file}`);
  writeFileSync(
    `${file}.tmp`,
    save.replace(dump, 'TauracleDump = {\n\t["schema"] = 1,\n\t["ack"] = true,\n}'),
  );
  renameSync(`${file}.tmp`, file);
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      character: { type: "string" },
      all: { type: "boolean" },
      out: { type: "string" },
      "strip-counts": { type: "boolean" },
    },
  });
  if (values["strip-counts"]) {
    const r = stripQuestDataCounts(join(repoRoot, "data", "quests"));
    printLine(`files=${r.files} changed=${r.changed.length} stripped=${r.stripped}`);
    process.exit(0);
  }
  const { wowRoot } = loadConfig();
  const wtf = join(wowRoot, "WTF");
  if (values.all) {
    const file = accountSavePath(wtf);
    if (!file)
      throw new Error(
        `no account-wide Tauracle save under ${wtf}: run /taur dump quests all in game, then /reload`,
      );
    refuseWhileGameRuns("write the quest data and acknowledge the dump");
    const dump = await readDump(file);
    const out = values.out ?? REFERENCE_DIR;
    const written = writeQuestData(dump, out, { prune: true });
    const copied = copyDumpInputs(
      out,
      addonRoot,
      questieVersion(join(wowRoot, "Interface", "AddOns")),
    );
    acknowledgeDump(file);
    printLine(
      `maps=${written.length} quests=${Object.keys(dump.quests ?? {}).length} npcs=${Object.keys(dump.npcs ?? {}).length} inputs=${copied.length} out=${out} acknowledged=${file}`,
    );
  } else {
    if (!values.character) throw new Error("--character or --all is required");
    const entries = await readJournal(wtf, values.character, { kind: "dump-quests" });
    for (const name of writeSnapshots(entries, join(repoRoot, "tests", "fixtures", "questiedb")))
      printLine(name);
  }
}
