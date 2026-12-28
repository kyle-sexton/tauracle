import { spawn as spawnProcess } from "node:child_process";
import { existsSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";

import { writeAtomic } from "../web.mjs";

export const ALERT_SENTINEL = "data/alert-failed.json";
export const ALERT_BODY_MAX = 20000;
const LOG_PART_MAX = 6000;
const LINE_MAX = 1000;
const TRUNCATED = "... (truncated)";

const TOAST_SCRIPT = [
  "[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]",
  "[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]",
  "$t = [System.Security.SecurityElement]::Escape($env:TAURACLE_TOAST_TITLE)",
  "$b = [System.Security.SecurityElement]::Escape($env:TAURACLE_TOAST_BODY)",
  '$xml = New-Object Windows.Data.Xml.Dom.XmlDocument; $xml.LoadXml("<toast><visual><binding template=`"ToastText02`"><text id=`"1`">$t</text><text id=`"2`">$b</text></binding></visual></toast>")',
  "$toast = [Windows.UI.Notifications.ToastNotification]::new($xml)",
  '[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier("Tauracle").Show($toast)',
].join("; ");

export function sendWindowsToast(
  title,
  body,
  { platform = process.platform, spawn = spawnProcess } = {},
) {
  if (platform !== "win32") return false;
  try {
    const child = spawn(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", TOAST_SCRIPT],
      {
        stdio: "ignore",
        windowsHide: true,
        env: {
          ...process.env,
          TAURACLE_TOAST_TITLE: title,
          TAURACLE_TOAST_BODY: body,
        },
      },
    );
    child?.on?.("error", () => {});
    child?.unref?.();
    return true;
  } catch {
    return false;
  }
}

const withoutFences = (text) => text.replace(/`{3,}/g, "'''");
const clipLine = (line) =>
  line.length > LINE_MAX ? `${line.slice(0, LINE_MAX - TRUNCATED.length)}${TRUNCATED}` : line;

function clipLines(lines, max) {
  if (lines.join("\n").length <= max) return lines;
  let room = max - TRUNCATED.length;
  const cut = lines.findIndex((line) => {
    room -= line.length + 1;
    return room < 0;
  });
  return [...lines.slice(0, cut), TRUNCATED];
}

const clipFromEnd = (lines, max) => clipLines(lines.toReversed(), max).toReversed();

export function alertBody({
  ok = false,
  date,
  steps,
  tests,
  held,
  notes = [],
  failedLines = [],
  logTail,
  scrub,
}) {
  const list = (items) => items.map((i) => `- \`${i}\``).join("\n");
  const publicLines = (lines) =>
    withoutFences(scrub(lines.join("\n")))
      .split("\n")
      .map(clipLine);
  const head = publicLines([
    `The nightly refresh (\`node tools/refresh-run.mjs\`) of ${date} ${ok ? "ended well; please read the notes" : "needs attention"}.`,
    "",
    `**Failed steps:** ${steps.length ? steps.join(", ") : ok ? "none" : "none named"}`,
    ...(notes.length ? ["", "**Notes:**", ...notes.map((n) => `- ${n}`)] : []),
    ...(held.length
      ? [
          "",
          `**Held local branches** (in the main checkout; the next run recomputes from scratch):`,
          list(held),
        ]
      : []),
    ...(tests.length ? ["", "**Failing tests:**", list(tests.slice(0, 30))] : []),
  ]);
  const log = [
    ...(failedLines.length
      ? [
          "",
          "**Failed steps earlier in the log:**",
          "",
          "```text",
          ...clipLines(publicLines(failedLines), LOG_PART_MAX),
          "```",
        ]
      : []),
    "",
    "**Log tail** (`data/refresh-run.log`):",
    "",
    "```text",
    ...clipFromEnd(publicLines(logTail), LOG_PART_MAX),
    "```",
  ].join("\n");
  return [...clipLines(head, ALERT_BODY_MAX - log.length - 1), log].join("\n");
}

export function writeAlertFallback({
  repo,
  date,
  ok = false,
  steps = [],
  tests = [],
  held = [],
  notes = [],
  reason,
  scrub = (text) => text,
  now = () => new Date(),
  toast = sendWindowsToast,
}) {
  const path = join(repo, ALERT_SENTINEL);
  const record = {
    date,
    ok,
    reason: scrub(reason),
    steps,
    tests: tests.slice(0, 30).map(scrub),
    held,
    notes: notes.map(scrub),
    recordedAt: now().toISOString(),
  };
  let wrote = false;
  if (existsSync(dirname(path))) {
    try {
      writeAtomic(path, `${JSON.stringify(record, null, 2)}\n`);
      wrote = true;
    } catch {
      wrote = false;
    }
  }
  const summary = steps.length
    ? `Failed steps: ${steps.join(", ")} (${record.reason})`
    : `GitHub alert failed (${record.reason}); check data/refresh-run.log`;
  const toasted = toast(`Tauracle nightly refresh (${date})`, summary);
  return { path, wrote, toasted, record };
}

export function clearAlertFallback(repo) {
  const path = join(repo, ALERT_SENTINEL);
  if (!existsSync(path)) return false;
  try {
    rmSync(path, { force: true });
    return true;
  } catch {
    return false;
  }
}
