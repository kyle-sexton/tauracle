import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { runTooltips } from "../tools/forever/tooltips.mjs";
import { readLines } from "./jsonl-files.mjs";
import { tempDir } from "./temp-dir.mjs";

export const NETHER = "https://nether.wowhead.com/forever/tooltip";
const DAY = 86400000;

export const npcBody = (id, label = `Npc ${id}`) =>
  JSON.stringify({
    name: label,
    tooltip: `<table><tr><td><b class="q">${label}</b></td></tr><tr><td>Level 5 Beast (Normal)</td></tr></table>`,
  });

export function tooltipSandbox(t, { pages = {}, script = {}, ...defaults } = {}) {
  const dir = tempDir(t, "tauracle-tooltips-");
  let time = Date.parse("2026-12-04T12:00:00Z");
  const calls = [];
  const sleeps = [];
  const lines = [];
  const plain = async (url, init = {}) => {
    const headers = { ...init.headers };
    calls.push({ url, headers });
    const queued = script[url];
    if (queued?.length) return queued.shift();
    const body = pages[url];
    if (body === undefined) return { status: 404, text: '{"error":"Entity not found"}' };
    const etag = `W/"${createHash("sha256").update(body).digest("hex").slice(0, 8)}:71091"`;
    if (headers["If-None-Match"] === etag) return { status: 304, text: "", etag };
    return { status: 200, text: body, etag };
  };
  const run = (opts) =>
    runTooltips({
      types: ["npc"],
      web: {
        cacheRoot: join(dir, "raw"),
        rawCacheRoot: join(dir, "raw", ".raw"),
        ledgerPath: join(dir, "refresh.json"),
        now: () => new Date(time),
        plain,
        limits: {},
      },
      outRoot: join(dir, "out"),
      statePath: join(dir, "state", "wowhead-tooltip.json"),
      clock: () => time,
      sleep: async (ms) => {
        sleeps.push(ms);
        time += ms;
      },
      log: (line) => lines.push(line),
      ...defaults,
      ...opts,
    });
  const out = (f) => join(dir, "out", "wowhead-tooltip", f);
  return {
    dir,
    calls,
    sleeps,
    lines,
    pages,
    run,
    out,
    records: () => readLines(out("npc.jsonl")),
    npcManifest: () => JSON.parse(readFileSync(out("manifest.json"), "utf8")).types.npc,
    advanceDays: (d) => {
      time += d * DAY;
    },
  };
}
