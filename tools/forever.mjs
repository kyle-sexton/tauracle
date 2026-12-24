import { spawn } from "node:child_process";
import { once } from "node:events";
import {
  appendFileSync,
  closeSync,
  existsSync,
  mkdirSync,
  openSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import { basename, dirname, join } from "node:path";
import { parseArgs } from "node:util";

import { repoRoot } from "./config.mjs";
import { dailySteps, meter, runDaily } from "./forever/daily.mjs";
import { withRunLock } from "./forever/lib/runlock.mjs";
import { NORMALIZE_ARGS, normalize, normalizeOptions } from "./forever/normalize.mjs";
import { sourceReport } from "./forever/sources.mjs";
import { formatStale, staleOf } from "./forever/stale.mjs";
import { printLine } from "./print.mjs";
import { liveOptions } from "./web.mjs";

const STEPS = Object.freeze(["build", "db2", "lists", "tooltips", "pages", "foreverdb"]);
const SHOW_MISSING = 20;

export function reportOf(manifest) {
  const types = Object.entries(manifest?.types ?? {})
    .sort(([a], [b]) => (a < b ? -1 : 1))
    .map(([type, t]) => ({
      type,
      expected: t.expected,
      expectedBy: t.expectedBy ?? {},
      collected: t.collected,
      bySource: t.bySource ?? {},
      missingCount: t.missingCount,
      missing: (t.missing ?? []).slice(0, SHOW_MISSING),
      singleSource: t.singleSource,
      singleSourceBy: t.singleSourceBy ?? {},
      hiddenInClient: t.hiddenInClient,
      notInClient: t.notInClient,
      conflicts: t.conflicts ?? {},
      formatOnly: t.formatOnly ?? {},
      unresolved: t.unresolved ?? null,
      unresolvedIds: t.unresolvedIds ?? {},
    }));
  return { types };
}

function formatUnresolved(report) {
  const lines = [
    "unresolved (disagreements no data/authority.json rule settles; the store keeps no winner for them):",
  ];
  for (const t of report.types) {
    if (t.unresolved === null) {
      lines.push(
        `  ${t.type}: not recorded (store merged before the authority table; run normalize --force)`,
      );
      continue;
    }
    for (const [field, n] of Object.entries(t.unresolved).sort(
      ([a, x], [b, y]) => y - x || (a < b ? -1 : 1),
    )) {
      lines.push(`  ${t.type} ${field}=${n} e.g. ${(t.unresolvedIds[field] ?? []).join(",")}`);
    }
  }
  if (lines.length === 1) lines.push("  none");
  return lines;
}

const dash = (v) => (v === null || v === undefined ? "-" : v);
const pairs = (o) =>
  Object.entries(o)
    .map(([k, v]) => `${k}=${v}`)
    .join(" ") || "-";

const byCount = (o) => pairs(Object.fromEntries(Object.entries(o).sort(([, a], [, b]) => b - a)));

export function formatReport(report) {
  const lines = [];
  for (const t of report.types) {
    const conflicts = Object.values(t.conflicts).reduce((a, b) => a + b, 0);
    lines.push(
      `${t.type} expected=${dash(t.expected)} collected=${t.collected} missing=${t.missingCount} single=${t.singleSource} hidden=${dash(t.hiddenInClient)} notInClient=${dash(t.notInClient)} conflicts=${conflicts}`,
    );
    lines.push(`  expected by source: ${pairs(t.expectedBy)}`);
    lines.push(`  collected by source: ${pairs(t.bySource)}`);
    lines.push(`  single-source by source: ${pairs(t.singleSourceBy)}`);
    if (conflicts) lines.push(`  conflicts by field: ${byCount(t.conflicts)}`);
    if (Object.keys(t.formatOnly).length)
      lines.push(`  formatting only by field (not conflicts): ${byCount(t.formatOnly)}`);
    if (t.missingCount) {
      const named = t.missing.map((m) => `${m.id} (${m.reasons.join("; ")})`).join(", ");
      lines.push(
        t.missing.length
          ? `  missing ids (first ${t.missing.length} of ${t.missingCount}): ${named}`
          : `  missing ids: none known (${t.missingCount} by count only)`,
      );
    }
  }
  lines.push(...formatUnresolved(report));
  return `${lines.join("\n")}\n`;
}

function readReport(outRoot) {
  const path = join(outRoot, "store", "manifest.json");
  return existsSync(path) ? reportOf(JSON.parse(readFileSync(path, "utf8"))) : null;
}

function openRunLog(logPath, { log = printLine, now = () => new Date() } = {}) {
  const dir = dirname(logPath);
  mkdirSync(dir, { recursive: true });
  if (basename(dir) === ".work" && !existsSync(join(dir, ".gitignore")))
    writeFileSync(join(dir, ".gitignore"), "*\n");
  return (line) => {
    appendFileSync(logPath, `${now().toISOString()} ${line}\n`);
    log(line);
  };
}

export async function runForever({
  exec,
  normalize: runNormalize,
  report,
  logPath,
  log = printLine,
  now = () => new Date(),
}) {
  const write = openRunLog(logPath, { log, now });
  const failed = [];
  const step = async (name, fn) => {
    const started = Date.now();
    write(`step ${name} start`);
    let code;
    try {
      code = await fn();
    } catch (error) {
      write(`step ${name} error code=${error.code ?? "ERROR"} message=${error.message}`);
      code = 1;
    }
    write(`step ${name} exit=${code} ms=${Date.now() - started}`);
    if (code !== 0) failed.push(name);
  };
  write("run start");
  for (const name of STEPS) await step(name, () => exec(name));
  await step("normalize", async () => {
    await runNormalize(write);
    return 0;
  });
  await step("report", async () => {
    await report(write);
    return 0;
  });
  write(`run done failed=${failed.join(",") || "none"}`);
  return failed.length ? 1 : 0;
}

function execStep(step, { logPath, config }) {
  const fd = openSync(logPath, "a");
  const child = spawn(
    process.execPath,
    [join(repoRoot, "tools", "forever", `${step}.mjs`), ...(config ? ["--config", config] : [])],
    { cwd: repoRoot, stdio: ["ignore", fd, fd] },
  );
  return once(child, "exit")
    .then(([code]) => code ?? 1)
    .finally(() => closeSync(fd));
}

function fullReport({
  outRoot,
  overridesDir = join(repoRoot, "data", "overrides"),
  json = false,
  lists,
}) {
  const report = readReport(outRoot);
  const stale = staleOf({ root: outRoot, overridesDir, lists });
  if (json) return `${JSON.stringify({ ...(report ?? { types: [] }), stale }, null, 2)}\n`;
  const head = report
    ? formatReport(report)
    : `no store manifest under ${join(outRoot, "store")}; run node tools/forever/normalize.mjs\n`;
  return `${head}${[...formatStale(stale), ...sourceReport(outRoot)].join("\n")}\n`;
}

const readConfigFile = (path) => (existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : {});

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      report: { type: "boolean" },
      json: { type: "boolean" },
      run: { type: "boolean" },
      daily: { type: "boolean" },
      full: { type: "boolean" },
      "no-consensus": { type: "boolean" },
      config: { type: "string" },
      ...NORMALIZE_ARGS,
    },
  });
  const options = normalizeOptions(values);
  const show = (report) =>
    values.json ? `${JSON.stringify(report, null, 2)}\n` : formatReport(report);
  if (values.daily) {
    const logPath = join(repoRoot, ".work", "forever-daily.log");
    const log = openRunLog(logPath);
    process.exitCode = await withRunLock(
      async () => {
        const config = readConfigFile(values.config ?? join(repoRoot, "tauracle.config.json"));
        const { web, counts } = meter(liveOptions(config));
        const steps = dailySteps({
          config,
          web,
          root: options.inRoot,
          observedPath: options.observedPath,
          questsDir: options.questsDir,
          log,
        });
        steps.report = async (ctx) => {
          for (const line of fullReport({ outRoot: options.inRoot, lists: ctx.shared.lists })
            .trimEnd()
            .split("\n"))
            log(line);
          return { code: 0 };
        };
        log("daily start");
        return (
          await runDaily({
            steps,
            counts,
            statePath: join(options.inRoot, "state", "daily.json"),
            log,
            full: Boolean(values.full),
            noConsensus: Boolean(values["no-consensus"]),
          })
        ).code;
      },
      { log },
    );
  } else if (values.run) {
    const logPath = join(repoRoot, ".work", "forever-run.log");
    process.exitCode = await withRunLock(() =>
      runForever({
        logPath,
        exec: (step) => execStep(step, { logPath, config: values.config }),
        normalize: (log) => normalize({ ...options, log }),
        report: (log) => {
          const report = readReport(options.outRoot);
          for (const line of (report ? show(report) : "no store manifest\n").trimEnd().split("\n"))
            log(line);
        },
      }),
    );
  } else if (values.report) {
    process.stdout.write(fullReport({ outRoot: options.outRoot, json: values.json }));
  } else {
    console.error(
      "usage: node tools/forever.mjs --report [--json] [--out <dir>] | --run [--config <path>] | --daily [--full] [--no-consensus] [--config <path>]",
    );
    process.exitCode = 2;
  }
}
