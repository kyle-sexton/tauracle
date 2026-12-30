import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig, repoRoot } from "../config.mjs";
import { printLine } from "../print.mjs";
import { liveOptions, writeAtomic } from "../web.mjs";
import { formatAgainst, totals } from "./accuracy.mjs";
import { tocMetadata } from "./extract/lib.mjs";
import { badLines } from "./lib/jsonl.mjs";

export const SOURCES = Object.freeze({
  db2: { gives: "client tables: spells, items, zones, flights, talents" },
  "client-cache": { gives: "quests, NPCs and objects the server sent this client" },
  saves: { gives: "givers, turn-ins and places this account saw" },
  eglink: { gives: "what other players' clients saw: quests, givers, places" },
  foreverdb: { gives: "quests, NPCs, items, loot, recipes" },
  "wowhead-list": { gives: "names, levels, sides of everything listed" },
  "wowhead-tooltip": { gives: "item and spell text, NPC levels, places" },
  "wowhead-page": { gives: "every map's places, drops, sales, training" },
  questie: { gives: "quests, NPC and object places, drops", addon: "QuestieDB" },
  rxp: { gives: "guide givers, places and order, flight times, trainers", addon: "RXPGuides" },
  whatstraining: { gives: "trainer spells, levels and prices", addon: "WhatsTraining" },
  gatherlite: { gives: "herb and ore places", addon: "GatherLite" },
  pawn: { gives: "stat weights", addon: "Pawn" },
  nextstep: { gives: "quest spots and cave entrances", addon: "NextStep" },
  spoken: { gives: "quest sides, classes, chains", addon: "Spoken_Quests" },
  "dungeon-journal": { gives: "dungeon quests", addon: "ForeverDungeonJournal" },
  leatrix: { gives: "flight times", addon: "Leatrix_Plus" },
  ellesmere: {
    gives: "flown lengths, docks, zone exits, dungeon doors",
    addon: "EllesmereUIForeverEssentials",
  },
});

export const NO_FACTS = Object.freeze([
  [/^Tauracle/, "this addon"],
  [
    /^(Auctionator|Baganator|Chattynator|Syndicator|DialogueUI|DialogKey_Numy|ForeverLootSparkles|ForeverAuras.*|Details.*)$/,
    "interface only",
  ],
  [/^EUIStandaloneForeverEssentials$/, "the same tables as EllesmereUIForeverEssentials"],
  [
    /^(EllesmereUI(?!ForeverEssentials$).*|EnhanceQoL.*)$/,
    "interface, with copies of client tables read through db2",
  ],
  [
    /^(Questie|QuestieTrace)$/,
    "interface over QuestieDB; its saved sessions are read through saves",
  ],
  [
    /^(Spoken|SpokenContributions|Spoken_(Bosses|Places|Readables))$/,
    "spoken text; its saved contributions are read through saves",
  ],
  [/^SpokenQuestsAudio/, "sound files with Classic lookups"],
  [/^ForeverQuestTint$/, "colors by Classic quest id ranges"],
]);

const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : fallback;

export function installedAddons(addonsDir) {
  const out = {};
  for (const folder of readdirSync(addonsDir).sort()) {
    const dir = join(addonsDir, folder);
    if (!existsSync(dir) || !statSync(dir).isDirectory()) continue;
    const tocs = readdirSync(dir).filter((f) => f.endsWith(".toc"));
    const toc =
      tocs.find((f) => /_(Forever|Camelot)\.toc$/i.test(f)) ??
      tocs.find((f) => f === `${folder}.toc`) ??
      tocs[0];
    if (!toc) continue;
    const meta = tocMetadata(readFileSync(join(dir, toc), "utf8"));
    const project = Number(meta.get("X-Curse-Project-ID"));
    out[folder] = {
      version: meta.get("Version")?.trim() || "unknown",
      ...(project > 0 && { curse: project }),
    };
  }
  return out;
}

const isRead = (folder) =>
  Object.values(SOURCES).some((s) => s.addon === folder) ||
  NO_FACTS.some(([re]) => re.test(folder));

export function addonChanges(was, now) {
  const before = was ?? now;
  return {
    added: Object.keys(now).filter((f) => !before[f]),
    removed: Object.keys(before).filter((f) => !now[f]),
    updated: Object.keys(now)
      .filter((f) => before[f] && before[f].version !== now[f].version)
      .map((f) => `${f} ${before[f].version} -> ${now[f].version}`),
    unread: Object.keys(now).filter((f) => !isRead(f)),
  };
}

const versionOf = (manifest) => {
  const b = manifest?.build;
  return typeof b === "object" && b ? b.version : b ? String(b) : null;
};

function hashesIn(path) {
  const hashes = new Map();
  const bad = [];
  readFileSync(path, "utf8")
    .split("\n")
    .forEach((line, i) => {
      if (!line) return;
      try {
        const { id, hash } = JSON.parse(line);
        hashes.set(String(id), hash.slice(0, 12));
      } catch {
        bad.push(i + 1);
      }
    });
  return { hashes, bad };
}

function diffHashes(old, hashes) {
  const added = [...hashes.keys()].filter((id) => !old.has(id));
  const changed = [...hashes]
    .filter(([id, h]) => old.has(id) && old.get(id) !== h)
    .map(([id]) => id);
  const removed = [...old.keys()].filter((id) => !hashes.has(id));
  const ids = [...added, ...changed, ...removed];
  if (!ids.length) return null;
  return {
    added: added.length,
    removed: removed.length,
    changed: changed.length,
    ids: ids.slice(0, 5).map(Number),
  };
}

function unreadEntry(was, reason) {
  return {
    version: null,
    readAt: null,
    changedAt: null,
    files: {},
    records: 0,
    ...was,
    was: undefined,
    change: null,
    unread: reason,
  };
}

function readSourceFile({ root, dir, source, file, was, entry, change, damaged }) {
  const type = file.slice(0, -6);
  const path = join(dir, source, file);
  const { size, mtimeMs } = statSync(path);
  const before = was?.files?.[type];
  if (before?.size === size && before.mtimeMs === mtimeMs) {
    entry.files[type] = before;
    return;
  }
  const { hashes, bad } = hashesIn(path);
  if (bad.length) {
    damaged.push(badLines(file, bad));
    entry.files[type] = before ?? { records: hashes.size };
    return;
  }
  const hashPath = join(root, "state", "source-hashes", `${source}.${type}.txt`);
  const old =
    before && existsSync(hashPath)
      ? new Map(
          readFileSync(hashPath, "utf8")
            .split("\n")
            .filter(Boolean)
            .map((l) => l.split(" ")),
        )
      : null;
  entry.files[type] = { size, mtimeMs, records: hashes.size };
  if (old) {
    const diff = diffHashes(old, hashes);
    if (diff) change[type] = diff;
  } else if (was) {
    change[type] = { added: hashes.size, removed: 0, changed: 0, ids: [] };
  }
  writeAtomic(hashPath, [...hashes].map(([id, h]) => `${id} ${h}\n`).join(""));
}

function readSourceEntry({ root, dir, source, was, now }) {
  const files = readdirSync(join(dir, source))
    .filter((f) => f.endsWith(".jsonl"))
    .sort();
  if (!files.length) return null;
  const manifest = readJson(join(dir, source, "manifest.json"), null);
  const entry = {
    version: versionOf(manifest),
    readAt: manifest?.ranAt ?? null,
    changedAt: was?.changedAt ?? null,
    files: {},
    change: null,
  };
  const change = {};
  const damaged = [];
  for (const file of files)
    readSourceFile({ root, dir, source, file, was, entry, change, damaged });
  for (const type of Object.keys(was?.files ?? {}))
    if (!entry.files[type])
      change[type] = { added: 0, removed: was.files[type].records, changed: 0, ids: [] };
  if (!was) entry.change = { first: true };
  else if (Object.keys(change).length) entry.change = change;
  if (was?.version && was.version !== entry.version) entry.was = was.version;
  if (entry.change || entry.was) entry.changedAt = now().toISOString();
  entry.records = Object.values(entry.files).reduce((n, f) => n + f.records, 0);
  if (damaged.length) entry.unread = damaged.join("; ");
  return entry;
}

function sourceChanges({ root, failed = {}, now = () => new Date() }) {
  const statePath = join(root, "state", "sources.json");
  const state = readJson(statePath, {});
  const out = {};
  const dir = join(root, "out");
  for (const source of existsSync(dir) ? readdirSync(dir).sort() : []) {
    const was = state.sources?.[source];
    try {
      const entry = readSourceEntry({ root, dir, source, was, now });
      if (entry) out[source] = entry;
    } catch (error) {
      out[source] = unreadEntry(was, error.message);
    }
  }
  for (const [source, reason] of Object.entries(failed)) {
    out[source] ??= unreadEntry(state.sources?.[source]);
    out[source].unread = [reason, out[source].unread].filter(Boolean).join("; ");
  }
  const gone = Object.keys(state.sources ?? {}).filter((s) => !out[s]);
  writeAtomic(statePath, `${JSON.stringify({ ...state, sources: out }, null, 1)}\n`);
  return { sources: out, gone };
}

const RELEASES = (project) =>
  `https://www.curseforge.com/api/v1/mods/${project}/files?pageIndex=0&pageSize=20&sort=dateCreated&sortDescending=true&removeAlphas=true`;
const wholeVersion = (version) =>
  new RegExp(
    `(?<!\\d|\\d\\.)${RegExp.escape(String(version).replace(/^[v#]/i, ""))}(?![\\da-z]|\\.\\d)`,
    "i",
  );

export async function newestReleases({ plain, addons, game = "1.60" }) {
  const out = {};
  const byProject = new Map();
  for (const [folder, { curse, version }] of Object.entries(addons))
    if (curse && !byProject.has(curse)) byProject.set(curse, { folder, version });
  for (const [project, { folder, version }] of byProject) {
    try {
      const res = await plain(RELEASES(project), { headers: { Accept: "application/json" } });
      if (res.status !== 200) throw new Error(`HTTP ${res.status}`);
      const files = JSON.parse(res.text).data.filter(
        (f) => f.releaseType === 1 && f.gameVersions?.some((v) => v.startsWith(game)),
      );
      if (!files.length) throw new Error(`no release for ${game}`);
      const whole = wholeVersion(version);
      const at = files.findIndex((f) => whole.test(f.displayName) || whole.test(f.fileName));
      out[folder] = {
        installed: version,
        newest: files[0].displayName,
        date: files[0].dateCreated.slice(0, 10),
        newer: at < 0 ? null : at > 0,
      };
    } catch (error) {
      out[folder] = { installed: version, error: error.message };
    }
  }
  return out;
}

const changeText = (e) => {
  const unread = e.unread ? `could not be read (${e.unread})` : "";
  if (unread) return e.change ? `${unread}; ${changeText({ ...e, unread: undefined })}` : unread;
  if (!e.change) return e.was ? `version ${e.was} -> ${e.version}, same data` : "no change";
  if (e.change.first) return "first read";
  const types = Object.entries(e.change).map(
    ([type, c]) =>
      `${type} +${c.added} -${c.removed} ~${c.changed}${c.ids.length ? ` (${c.ids.join(",")}${c.added + c.removed + c.changed > c.ids.length ? ",.." : ""})` : ""}`,
  );
  return `${e.was ? `${e.was} -> ${e.version}: ` : ""}${types.join("; ")}`;
};

function formatAddonLines(addons) {
  const lines = [];
  for (const f of addons?.added ?? []) lines.push(`  addon ${f}: installed`);
  for (const f of addons?.removed ?? []) lines.push(`  addon ${f}: removed`);
  for (const f of addons?.updated ?? []) lines.push(`  addon ${f}`);
  for (const f of addons?.unread ?? [])
    lines.push(
      `  addon ${f}: new here, look whether it holds game data (tools/forever/sources.mjs)`,
    );
  return lines;
}

function formatReleaseLines(releases) {
  const lines = [];
  for (const [f, r] of Object.entries(releases)) {
    if (r.newer)
      lines.push(`  addon ${f}: ${r.installed} installed, ${r.newest} released ${r.date}`);
    else if (r.newer === null)
      lines.push(
        `  addon ${f}: ${r.installed} installed, not among the listed releases; newest ${r.newest} of ${r.date}`,
      );
    else if (r.error) lines.push(`  addon ${f}: newest release not read (${r.error})`);
  }
  return lines;
}

function formatChanges({ sources, gone = [], addons, releases = {} }) {
  const lines = ["what changed since the last run"];
  for (const [source, e] of Object.entries(sources))
    lines.push(`  ${source} ${e.version ?? e.readAt?.slice(0, 10) ?? "-"}: ${changeText(e)}`);
  for (const source of gone) lines.push(`  ${source}: gone`);
  return [...lines, ...formatAddonLines(addons), ...formatReleaseLines(releases)];
}

export function formatTable({ state, accuracy }) {
  const rows = Object.entries(SOURCES)
    .filter(([s]) => state?.sources?.[s])
    .map(([s, { gives }]) => {
      const e = state.sources[s];
      const [right, judged] = totals(accuracy?.sources?.[s]);
      return [
        s,
        gives,
        e.version ?? e.readAt?.slice(0, 10) ?? "-",
        String(e.records),
        judged ? `${((100 * right) / judged).toFixed(1)}% of ${judged}` : "-",
      ];
    });
  if (!rows.length) return ["sources: none measured yet (node tools/forever/sources.mjs)"];
  const head = ["source", "gives", "version", "records", "right"];
  const width = head.map((h, i) => Math.max(h.length, ...rows.map((r) => r[i].length)));
  return [
    "sources",
    ...[head, ...rows].map(
      (r) =>
        `  ${r
          .map((c, i) => c.padEnd(width[i]))
          .join("  ")
          .trimEnd()}`,
    ),
  ];
}

export function sourceReport(root) {
  const state = readJson(join(root, "state", "sources.json"), null);
  const accuracy = readJson(join(root, "state", "accuracy.json"), null);
  const lines = [
    ...formatTable({ state, accuracy }),
    ...(accuracy ? formatAgainst(accuracy.duels) : []),
  ];
  return state?.sources
    ? [
        ...lines,
        ...formatChanges({
          sources: state.sources,
          gone: state.gone,
          addons: state.addonChanges,
          releases: state.releases,
        }),
      ]
    : lines;
}

export async function runSources({
  root = join(repoRoot, "data", "forever"),
  addonsDir = null,
  plain = null,
  failed = {},
  now = () => new Date(),
} = {}) {
  const statePath = join(root, "state", "sources.json");
  const before = readJson(statePath, {});
  const { sources, gone } = sourceChanges({ root, failed, now });
  const installed = addonsDir && existsSync(addonsDir) ? installedAddons(addonsDir) : null;
  const releases =
    installed && plain
      ? await newestReleases({ plain, addons: installed })
      : (before.releases ?? {});
  const state = {
    checkedAt: now().toISOString(),
    sources,
    gone,
    addons: installed ?? before.addons,
    addonChanges: installed ? addonChanges(before.addons, installed) : undefined,
    releases,
  };
  writeAtomic(statePath, `${JSON.stringify(state, null, 1)}\n`);
  return formatChanges({ sources, gone, addons: state.addonChanges, releases });
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: { out: { type: "string" }, addons: { type: "string" }, releases: { type: "boolean" } },
  });
  const addonsDir = values.addons ?? join(loadConfig().wowRoot, "Interface", "AddOns");
  for (const line of await runSources({
    ...(values.out && { root: values.out }),
    addonsDir,
    plain: values.releases ? liveOptions({}).plain : null,
  }))
    printLine(line);
}
