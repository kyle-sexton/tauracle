// tools/forever/tooltips.mjs over tools/web.mjs with an injected server: contract outputs and manifest, a same-day
// rerun with no requests, a next-day rerun of conditional requests answered 304, a stopped run that resumes without
// asking again for what it already read, back-off on 429/503, and where each type's ids come from.

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { withBackoff } from "../tools/forever/lib/tooltip.mjs";
import { inputIds } from "../tools/forever/tooltips.mjs";
import { byCodeUnit } from "../tools/order.mjs";
import { fixtureText, writeLines } from "./jsonl-files.mjs";
import { tempDir } from "./temp-dir.mjs";
import { NETHER, npcBody, tooltipSandbox } from "./tooltip-sandbox.mjs";

const fixture = (name) => fixtureText("forever", "wowhead-tooltip", `${name}.txt`);
const AREAS = new Map([[14, 1411]]);
const sandbox = (t, opts) => tooltipSandbox(t, { areas: AREAS, ...opts });

const NPC_PAGES = {
  [`${NETHER}/npc/3100`]: fixture("npc-3100"),
  [`${NETHER}/npc/3156`]: fixture("npc-3156"),
};

test("a run writes one record per tooltip sorted by id, and a manifest naming each id that failed with its code", async (t) => {
  const s = sandbox(t, { pages: NPC_PAGES });
  await s.run({ ids: { npc: [3156, 1, 3100] } });
  const records = s.records();
  assert.deepEqual(
    records.map((r) => r.id),
    [3100, 3156],
  );
  assert.deepEqual(records[1], {
    id: 3156,
    type: "npc",
    source: "wowhead-tooltip",
    fields: {
      name: "Nartok",
      level: 9,
      zoneIds: [14],
      spawns: [{ uiMapId: 1411, x: 40.6, y: 68.4 }],
      extra: {
        title: "Warlock Trainer",
        creatureType: "Humanoid",
        rank: "Normal",
        lines: ["Orgrimmar"],
        completionCategory: 7,
      },
    },
    hash: createHash("sha256").update(fixture("npc-3156")).digest("hex"),
  });
  const manifest = JSON.parse(readFileSync(s.out("manifest.json"), "utf8"));
  assert.equal(manifest.source, "wowhead-tooltip");
  assert.equal(manifest.ranAt, "2026-12-04T12:00:00.000Z");
  const npc = manifest.types.npc;
  assert.equal(npc.expected, 3);
  assert.equal(npc.collected, 2);
  assert.deepEqual(npc.missing, [1]);
  assert.equal(npc.missingCount, 1);
  assert.deepEqual(npc.failed, [{ id: 1, code: "HTTP_404" }]);
  assert.equal(
    npc.hash,
    createHash("sha256")
      .update(readFileSync(s.out("npc.jsonl")))
      .digest("hex"),
  );
  assert.equal(s.calls.length, 3);
  assert.match(
    s.lines.at(-1),
    /^done npc expected=3 collected=2 failed=1 via=plain:2 requests=3\b/,
  );
});

test("a same-day rerun makes no request and writes the same bytes", async (t) => {
  const s = sandbox(t, { pages: NPC_PAGES });
  await s.run({ ids: { npc: [3100, 3156, 1] } });
  const first = readFileSync(s.out("npc.jsonl"));
  s.advanceDays(0.5);
  await s.run({ ids: { npc: [3100, 3156, 1] } });
  assert.equal(s.calls.length, 3, "no request after the first run");
  assert.deepEqual(readFileSync(s.out("npc.jsonl")), first);
  assert.match(s.lines.at(-1), /requests=0\b/);
});

test("a next-day rerun sends only conditional requests, answered 304, and keeps the records; a 404 waits out its retry window", async (t) => {
  const s = sandbox(t, { pages: NPC_PAGES });
  await s.run({ ids: { npc: [3100, 3156, 1] } });
  const first = readFileSync(s.out("npc.jsonl"));
  s.advanceDays(2);
  await s.run({ ids: { npc: [3100, 3156, 1] } });
  const next = s.calls.slice(3);
  assert.deepEqual(next.map((c) => c.url).sort(byCodeUnit), [
    `${NETHER}/npc/3100`,
    `${NETHER}/npc/3156`,
  ]);
  assert.ok(
    next.every((c) => c.headers["If-None-Match"]),
    "every request carries the stored ETag",
  );
  assert.deepEqual(readFileSync(s.out("npc.jsonl")), first);
  assert.match(s.lines.at(-1), /via=not-modified:2 requests=2\b/);
});

test("a stopped run resumes the next day without asking again for the ids it finished", async (t) => {
  const ids = Array.from({ length: 120 }, (_, i) => i + 1);
  const s = sandbox(t, {
    pages: Object.fromEntries(ids.map((id) => [`${NETHER}/npc/${id}`, npcBody(id)])),
  });
  await s.run({ ids: { npc: ids }, max: 60 });
  assert.equal(s.calls.length, 60);
  s.advanceDays(2);
  await s.run({ ids: { npc: ids } });
  const resumed = s.calls.slice(60).map((c) => Number(c.url.split("/").at(-1)));
  assert.deepEqual(
    resumed.sort((a, b) => a - b),
    ids.slice(60),
  );
  assert.equal(s.records().length, 120);
  s.advanceDays(2);
  await s.run({ ids: { npc: ids } });
  assert.equal(
    s.calls.slice(120).filter((c) => !c.headers["If-None-Match"]).length,
    0,
    "a finished run is followed by conditional requests only",
  );
});

test("a 429 pauses for its Retry-After and a 503 without one backs off exponentially, then the tooltip is read", async (t) => {
  const url = `${NETHER}/npc/3100`;
  const s = sandbox(t, {
    pages: NPC_PAGES,
    script: {
      [url]: [
        { status: 429, text: "slow down", retryAfter: "3" },
        { status: 503, text: "" },
        { status: 503, text: "" },
      ],
    },
  });
  await s.run({ ids: { npc: [3100] } });
  assert.deepEqual(s.sleeps, [3000, 2000, 4000]);
  assert.equal(
    JSON.parse(readFileSync(s.out("npc.jsonl"), "utf8")).fields.name,
    "Elder Mottled Boar",
  );
  assert.ok(s.lines.some((l) => /^backoff status=429 .*ms=3000/.test(l)));
});

test("a pause one request takes holds back the next request", async () => {
  let now = 0;
  const waited = [];
  const replies = [{ status: 429, retryAfter: "10" }, { status: 200 }, { status: 200 }];
  const plain = withBackoff(async () => replies.shift(), {
    clock: () => now,
    sleep: async (ms) => {
      waited.push(ms);
      now += ms;
    },
  });
  assert.equal((await plain("a")).status, 200);
  now -= 4000;
  assert.equal((await plain("b")).status, 200);
  assert.deepEqual(waited, [10000, 4000]);
});

test("a tooltip that failed on a 503 is asked for again on the next run, unlike a 404", async (t) => {
  const url = `${NETHER}/npc/3100`;
  const s = sandbox(t, {
    pages: NPC_PAGES,
    script: { [url]: Array.from({ length: 6 }, () => ({ status: 503, text: "" })) },
  });
  await s.run({ ids: { npc: [3100, 1] } });
  assert.deepEqual(s.npcManifest().failed, [
    { id: 1, code: "HTTP_404" },
    { id: 3100, code: "HTTP_503" },
  ]);
  const before = s.calls.length;
  await s.run({ ids: { npc: [3100, 1] } });
  assert.deepEqual(
    s.calls.slice(before).map((c) => c.url),
    [url],
  );
  assert.equal(s.npcManifest().collected, 1);
});

test("ids come from the Wowhead list, else the DB2 rows, else --ids; --ids narrows a list", (t) => {
  const root = tempDir(t, "tauracle-tooltip-ids-");
  const write = (source, type, ids) =>
    writeLines(
      join(root, source, `${type}.jsonl`),
      ids.map((id) => ({ id, type, source })),
    );
  write("wowhead-list", "item", [30, 10, 20]);
  write("db2", "item", [10, 20, 30, 40]);
  write("db2", "spell", [133, 116]);
  assert.deepEqual(inputIds({ type: "item", outRoot: root }), {
    ids: [10, 20, 30],
    from: "wowhead-list",
  });
  assert.deepEqual(inputIds({ type: "item", outRoot: root, idsArg: "15-30" }), {
    ids: [20, 30],
    from: "wowhead-list",
  });
  assert.deepEqual(inputIds({ type: "spell", outRoot: root }), { ids: [116, 133], from: "db2" });
  assert.deepEqual(inputIds({ type: "zone", outRoot: root, idsArg: "12-14" }), {
    ids: [12, 13, 14],
    from: "ids",
  });
  assert.equal(inputIds({ type: "zone", outRoot: root }), null);
  assert.equal(existsSync(join(root, "wowhead-tooltip")), false);
});

test("--ids refreshes that range only: the other records, the last full re-check and the resume point stay", async (t) => {
  const ids = [1, 2, 3, 4, 5];
  const s = sandbox(t, {
    pages: Object.fromEntries(ids.map((id) => [`${NETHER}/npc/${id}`, npcBody(id)])),
  });
  writeLines(
    join(s.dir, "out", "wowhead-list", "npc.jsonl"),
    ids.map((id) => ({ id, type: "npc", hash: `h${id}` })),
  );
  const typeState = () =>
    JSON.parse(readFileSync(join(s.dir, "state", "wowhead-tooltip.json"), "utf8")).types.npc;
  const opts = { build: "B1" };
  await s.run(opts);
  const [records, state] = [readFileSync(s.out("npc.jsonl"), "utf8"), typeState()];

  s.advanceDays(8);
  await s.run({ ...opts, idsArg: "2-3" });
  assert.equal(s.calls.length, 7);
  assert.equal(readFileSync(s.out("npc.jsonl"), "utf8"), records);
  assert.equal(typeState().fullAt, state.fullAt);
  assert.deepEqual([s.npcManifest().expected, s.npcManifest().collected], [5, 5]);

  await s.run({ ...opts, max: 2 });
  await s.run({ ...opts, idsArg: "4-5", max: 1 });
  await s.run({ ...opts, idsArg: "4-5", max: 1 });
  assert.deepEqual(
    s.calls.slice(9).map((c) => c.url),
    [`${NETHER}/npc/4`, `${NETHER}/npc/5`],
  );
  assert.equal(typeState().watermark, 2);
  await s.run(opts);
  assert.deepEqual(
    s.calls.slice(11).map((c) => c.url),
    [`${NETHER}/npc/3`, `${NETHER}/npc/4`, `${NETHER}/npc/5`],
  );
  assert.equal(readFileSync(s.out("npc.jsonl"), "utf8"), records);
});

test("--ids runs keep the expected count of the whole file, and the done line describes the range alone", async (t) => {
  const pages = Object.fromEntries([1, 3, 4, 5].map((id) => [`${NETHER}/npc/${id}`, npcBody(id)]));
  const typeManifest = (s) => {
    const { expected, collected, missing } = s.npcManifest();
    return { expected, collected, missing };
  };

  const unlisted = sandbox(t, { pages });
  await unlisted.run({ idsArg: "1-2" });
  assert.deepEqual(typeManifest(unlisted), { expected: 2, collected: 1, missing: [2] });
  await unlisted.run({ idsArg: "3-6" });
  assert.deepEqual(typeManifest(unlisted), { expected: 6, collected: 4, missing: [2, 6] });
  assert.match(unlisted.lines.at(-1), /^done npc expected=4 collected=3 failed=1 /);

  const listed = sandbox(t, { pages });
  writeLines(
    join(listed.dir, "out", "wowhead-list", "npc.jsonl"),
    [1, 2, 3, 4, 5, 6].map((id) => ({ id, type: "npc" })),
  );
  await listed.run({ idsArg: "1-2" });
  assert.deepEqual(typeManifest(listed), { expected: 6, collected: 1, missing: [2] });
  await listed.run();
  await listed.run({ idsArg: "1-2" });
  assert.deepEqual(typeManifest(listed), { expected: 6, collected: 4, missing: [2, 6] });
  assert.match(listed.lines.at(-1), /^done npc expected=2 collected=1 failed=1 /);
});
