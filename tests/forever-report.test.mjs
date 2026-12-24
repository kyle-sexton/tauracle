import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { normalize } from "../tools/forever/normalize.mjs";
import { formatReport, reportOf, runForever } from "../tools/forever.mjs";
import { putSource } from "./jsonl-files.mjs";
import { tempDir } from "./temp-dir.mjs";

const TOOL = join(import.meta.dirname, "..", "tools", "forever.mjs");
const rec = (source, id, fields) => ({ id, type: "item", source, fields, hash: "h" });

const sandbox = (t) => tempDir(t, "tauracle-forever-report-");

const report = (root, ...flags) =>
  execFileSync(process.execPath, [TOOL, "--report", ...flags, "--out", root], { encoding: "utf8" });

function world(root) {
  putSource(
    root,
    "db2",
    "item",
    [rec("db2", 1, { name: "A" }), rec("db2", 2, { name: "B" }), rec("db2", 3, { name: "C" })],
    { expected: 7, collected: 3, hiddenInClient: 2 },
  );
  putSource(
    root,
    "wowhead-list",
    "item",
    [
      rec("wowhead-list", 2, { name: "B" }),
      rec("wowhead-list", 3, { name: "Cee" }),
      rec("wowhead-list", 4, { name: "D" }),
    ],
    { expected: 4, collected: 3 },
  );
  putSource(root, "wowhead-tooltip", "item", [rec("wowhead-tooltip", 3, { name: "C" })], {
    expected: 4,
    collected: 1,
    missing: [2, 9],
    failed: [
      { id: 9, code: "HTTP_404" },
      { id: 2, code: "HTTP_500" },
    ],
  });
}

test("the report counts expected, collected, missing, single-source, hidden and conflicts per type", async (t) => {
  const root = sandbox(t);
  world(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const manifest = JSON.parse(readFileSync(join(root, "store", "manifest.json"), "utf8"));
  const [item] = reportOf(manifest).types;
  assert.equal(item.type, "item");
  assert.deepEqual(
    {
      expected: item.expected,
      collected: item.collected,
      missingCount: item.missingCount,
      singleSource: item.singleSource,
      hiddenInClient: item.hiddenInClient,
      notInClient: item.notInClient,
    },
    {
      expected: 7,
      collected: 4,
      missingCount: 3,
      singleSource: 2,
      hiddenInClient: 2,
      notInClient: 1,
    },
  );
  assert.deepEqual(item.expectedBy, { db2: 7, "wowhead-list": 4, "wowhead-tooltip": 4 });
  assert.deepEqual(item.bySource, { db2: 3, "wowhead-list": 3, "wowhead-tooltip": 1 });
  assert.deepEqual(item.singleSourceBy, { db2: 1, "wowhead-list": 1 });
  assert.deepEqual(item.missing, [
    { id: 9, reasons: ["wowhead-tooltip HTTP_404", "wowhead-tooltip missing"] },
  ]);
  assert.deepEqual(item.conflicts, { name: 1 });
});

test("the text report lists at most 20 missing ids per type", () => {
  const missing = Array.from({ length: 25 }, (_, i) => ({
    id: i + 1,
    reasons: ["wowhead-tooltip HTTP_404"],
  }));
  const manifest = {
    types: {
      npc: {
        expected: 30,
        expectedBy: { "wowhead-list": 30 },
        collected: 5,
        bySource: { "wowhead-list": 5 },
        singleSource: 5,
        singleSourceBy: { "wowhead-list": 5 },
        conflicts: {},
        hiddenInClient: null,
        notInClient: null,
        missing,
        missingCount: 25,
      },
    },
  };
  const text = formatReport(reportOf(manifest));
  assert.match(
    text,
    /^npc expected=30 collected=5 missing=25 single=5 hidden=- notInClient=- conflicts=0$/m,
  );
  assert.doesNotMatch(text, /formatting only/, "no formatting-only line for a type without any");
  manifest.types.npc.formatOnly = { name: 2, spawns: 5 };
  assert.match(
    formatReport(reportOf(manifest)),
    /^ {2}formatting only by field \(not conflicts\): spawns=5 name=2$/m,
  );
  const ids = /missing ids \(first 20 of 25\): (.*)$/m.exec(text)[1].split(", ");
  assert.deepEqual(
    [ids.length, ids[0], ids[19]],
    [20, "1 (wowhead-tooltip HTTP_404)", "20 (wowhead-tooltip HTTP_404)"],
  );
});

test("node tools/forever.mjs --report --json prints the report and exits 0; with no store it says so and exits 0", async (t) => {
  const root = sandbox(t);
  const empty = report(root);
  assert.match(empty, /no store manifest/);
  world(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const json = JSON.parse(report(root, "--json"));
  assert.deepEqual(
    [json.types[0].type, json.types[0].collected, json.types[0].missingCount],
    ["item", 4, 3],
  );
  const text = report(root);
  assert.match(
    text,
    /^item expected=7 collected=4 missing=3 single=2 hidden=2 notInClient=1 conflicts=1$/m,
  );
});

test("--run runs build, db2, lists, tooltips, pages, foreverdb, normalize, report in order; a failed step does not stop the rest", async (t) => {
  const root = sandbox(t);
  const ran = [];
  const logPath = join(root, ".work", "forever-run.log");
  const code = await runForever({
    logPath,
    exec: async (step) => {
      ran.push(step);
      return step === "lists" ? 1 : 0;
    },
    normalize: async () => {
      ran.push("normalize");
    },
    report: async () => {
      ran.push("report");
    },
    log: () => {},
  });
  assert.deepEqual(ran, [
    "build",
    "db2",
    "lists",
    "tooltips",
    "pages",
    "foreverdb",
    "normalize",
    "report",
  ]);
  assert.equal(code, 1);
  const log = readFileSync(logPath, "utf8");
  assert.match(log, /step lists exit=1/);
  assert.match(log, /run done failed=lists/);
});
