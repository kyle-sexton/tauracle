import { join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig } from "./config.mjs";
import { readJournal } from "./journal.mjs";
import { printLine } from "./print.mjs";

const KILLER_ENV = { FALLING: "falling", DROWNING: "drowning" };

export function deathEntries(entries) {
  return entries.filter((e) => e.kind === "death");
}

const list = (v) => (Array.isArray(v) ? v : v && typeof v === "object" ? Object.values(v) : []);

function levelText(a, playerLevel) {
  if (a.level == null) return "?";
  if (a.level < 0) return "??";
  const shown = a.levelMax && a.levelMax !== a.level ? `${a.level}-${a.levelMax}` : `${a.level}`;
  if (playerLevel == null) return shown;
  const d = (a.levelMax ?? a.level) - playerLevel;
  return `${shown} (${d >= 0 ? "+" : ""}${d})`;
}

const TIMELINE_FORMATTERS = {
  hit: (e) =>
    `${e.who ?? "?"} hit you${e.what && e.what !== "melee" ? ` with ${e.what}` : ""} for ${e.amount ?? "?"}${e.over ? ` (overkill ${e.over})` : ""}`,
  heal: (e) => `healed ${e.amount ?? "?"} by ${e.what ?? "?"}${e.who ? ` (${e.who})` : ""}`,
  cast: (e) => `you cast ${e.what}${e.who ? ` on ${e.who}` : ""}`,
  failed: (e) => `your ${e.what} failed${e.over ? `: ${e.over}` : ""}`,
  interrupted: (e) => `${e.who ?? "?"} interrupted your ${e.what ?? "cast"}`,
  debuff: (e) => `${e.what} on you${e.who ? ` from ${e.who}` : ""}`,
  faded: (e) => `${e.what} faded`,
  died: () => "you died",
};

function timelineLine(e) {
  const t = `${e.t.toFixed(1).padStart(6)} s`;
  const formatter = TIMELINE_FORMATTERS[e.k];
  const body = formatter ? formatter(e) : `${e.k} ${e.who ?? ""} ${e.what ?? ""}`.trimEnd();
  return `${t}  ${body}`;
}

function formatKillerLine(k) {
  const by = k.env
    ? (KILLER_ENV[k.env] ?? k.env.toLowerCase())
    : `${k.name ?? "?"}${k.spell && k.spell !== "melee" ? ` ${k.spell}` : ""}`;
  return `  Killing blow: ${by} ${k.amount ?? "?"}${k.overkill ? ` (overkill ${k.overkill})` : ""}`;
}

function formatAttackerLine(a, playerLevel) {
  const rank = a.rank && a.rank !== "normal" ? ` ${a.rank}` : "";
  const from = a.from === "db" ? ", level from QuestieDB" : "";
  const spell = a.spell && a.spell !== "melee" ? ` (${a.spell})` : "";
  return `    ${a.name} ${levelText(a, playerLevel)}${rank}: ${a.damage} in ${a.hits} hit${a.hits === 1 ? "" : "s"}, biggest ${a.biggest}${spell}, joined at ${a.first} s${from}`;
}

function formatMember(m) {
  const status = m.dead ? " dead" : m.health == null ? "" : ` ${m.health}%`;
  return `${m.class ?? "?"} ${m.level ?? "?"}${status}`;
}

function appendDeathTimeline(out, r) {
  const timeline = list(r.timeline);
  if (timeline.length) {
    out.push("  Timeline:");
    for (const e of timeline) out.push(`    ${timelineLine(e)}`);
  } else if (!r.log) {
    out.push("  Timeline: no combat log events reached Tauracle in this fight.");
  }
}

function formatDeathMeta(r, head) {
  const where = [r.zone, r.subzone].filter(Boolean).join(", ") || "?";
  const who = [r.class, r.spec, r.form && `in ${r.form}`].filter(Boolean).join(" ");
  const group =
    r.group?.kind && r.group.kind !== "solo" ? `${r.group.kind} of ${r.group.size}` : "solo";
  return [
    `${head}, ${where}`,
    `  ${who || "?"}, ${group}, health ${r.healthMax ?? "?"}, mana ${r.manaMax ?? "?"}`,
    `  Verdict: ${r.verdict ?? "?"}`,
    `  Causes: ${list(r.causes).join(", ") || "none found"}`,
  ];
}

function formatPressedLine(r) {
  const p = r.pressed ?? {};
  const casts = list(r.casts).map(
    (c) => `${c.name} x${c.n}${c.failed ? ` (${c.failed} failed)` : ""}`,
  );
  return `  Pressed: Panic ${p.panic ?? 0}, Heal ${p.heal ?? 0}; casts: ${casts.join(", ") || "none"}`;
}

export function formatDeath(entry, clock) {
  const d = entry.data ?? {};
  const r = d.record;
  const head = `Death at ${clock(entry.time)}, level ${d.level ?? "?"}, route step ${d.step ?? "none"}`;
  if (!r) return [head, "  No retrospective: this death was saved before the death recorder."];
  const out = formatDeathMeta(r, head);
  if (r.killer) out.push(formatKillerLine(r.killer));
  if (r.seconds != null)
    out.push(
      `  Fight: ${r.seconds} s from the first hit; took ${r.taken ?? 0} in ${r.hits ?? 0} hits; healed ${r.healed ?? 0}`,
    );
  const attackers = list(r.attackers);
  if (attackers.length)
    out.push("  Attackers:", ...attackers.map((a) => formatAttackerLine(a, r.level)));
  out.push(formatPressedLine(r));
  const debuffs = list(r.debuffs).map((x) => (x.from ? `${x.name} (${x.from})` : x.name));
  if (debuffs.length) out.push(`  Debuffs: ${debuffs.join(", ")}`);
  const members = list(r.group?.members).map(formatMember);
  if (members.length) out.push(`  Group: ${members.join(", ")}`);
  if (r.healerYards != null) out.push(`  Spirit healer: ${r.healerYards} yards`);
  appendDeathTimeline(out, r);
  return out;
}

function counted(map) {
  return [...map]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .map(([k, n]) => `${k} ${n}`)
    .join(", ");
}

export function aggregate(entries) {
  const deaths = deathEntries(entries);
  const zones = new Map();
  const causes = new Map();
  let unrecorded = 0;
  for (const e of deaths) {
    const r = e.data?.record;
    if (!r) {
      unrecorded += 1;
      continue;
    }
    const zone = r.zone || "?";
    zones.set(zone, (zones.get(zone) ?? 0) + 1);
    for (const c of list(r.causes)) causes.set(c, (causes.get(c) ?? 0) + 1);
  }
  const out = [
    `${deaths.length} death${deaths.length === 1 ? "" : "s"}${unrecorded ? `, ${unrecorded} saved before the death recorder` : ""}`,
  ];
  if (zones.size) out.push(`  By zone: ${counted(zones)}`);
  if (causes.size) out.push(`  By cause: ${counted(causes)}`);
  return out;
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: { character: { type: "string" }, last: { type: "boolean" }, all: { type: "boolean" } },
  });
  if (!values.character) throw new Error("--character is required");
  const entries = await readJournal(join(loadConfig().wowRoot, "WTF"), values.character, {
    kind: "death",
  });
  const clock = (t) => new Date(t * 1000).toLocaleString();
  const shown = values.last ? entries.slice(-1) : entries;
  for (const e of shown) {
    for (const line of formatDeath(e, clock)) printLine(line);
    printLine("");
  }
  if (!values.last) for (const line of aggregate(entries)) printLine(line);
  process.exitCode = entries.length ? 0 : 1;
}
