import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { repoRoot, tocInterface } from "../tools/config.mjs";
import {
  buildChanged,
  buildStatus,
  currentBuild,
  interfaceOf,
  localBuild,
  parseBuildInfo,
} from "../tools/forever/build.mjs";
import { tempDir } from "./temp-dir.mjs";

const BUILD_INFO = [
  "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Version!STRING:0|Product!STRING:0",
  "us|0|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb|11.2.7.64000|wow",
  "us|1|11111111222222223333333344444444|d7c85042ebbd42c5df3f9017ac0c1272|1.60.1.71139|wowf",
  "",
].join("\r\n");
const BUILDS = {
  wow: [
    {
      product: "wow",
      version: "11.2.7.64000",
      created_at: "2026-11-01 10:00:00",
      build_config: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    },
  ],
  wowf: [
    {
      product: "wowf",
      version: "1.60.1.71139",
      created_at: "2026-11-25 19:13:07",
      build_config: "11111111222222223333333344444444",
    },
    {
      product: "wowf",
      version: "1.60.1.71091",
      created_at: "2026-11-24 15:21:07",
      build_config: "55555555666666667777777788888888",
    },
  ],
};

function sandbox(t, { buildInfo = BUILD_INFO, builds = BUILDS } = {}) {
  const dir = tempDir(t, "tauracle-build-");
  const wowRoot = join(dir, "game", "_forever_");
  mkdirSync(wowRoot, { recursive: true });
  writeFileSync(join(dir, "game", ".build.info"), buildInfo);
  const calls = [];
  const web = {
    cacheRoot: join(dir, "cache"),
    rawCacheRoot: join(dir, "raw"),
    ledgerPath: join(dir, "refresh.json"),
    now: () => new Date("2026-12-03T12:00:00Z"),
    plain: async (url) => {
      calls.push(url);
      return { status: 200, text: JSON.stringify(builds) };
    },
  };
  return { dir, wowRoot, web, calls };
}

test("parseBuildInfo keys each row by the column name without its type suffix", () => {
  const rows = parseBuildInfo(BUILD_INFO);
  assert.equal(rows.length, 2);
  assert.equal(rows[1].Product, "wowf");
  assert.equal(rows[1]["Build Key"], "11111111222222223333333344444444");
  assert.equal(rows[1].Version, "1.60.1.71139");
});

test("localBuild reads the active wowf row from the .build.info beside the flavor folder", (t) => {
  const { wowRoot } = sandbox(t);
  assert.deepEqual(localBuild({ wowRoot }), {
    product: "wowf",
    version: "1.60.1.71139",
    buildKey: "11111111222222223333333344444444",
  });
});

test("localBuild throws BUILD_INFO_PRODUCT when the install has no row for the product", (t) => {
  const { wowRoot } = sandbox(t, { buildInfo: BUILD_INFO.split("\r\n").slice(0, 2).join("\n") });
  assert.throws(
    () => localBuild({ wowRoot }),
    (e) => e.code === "BUILD_INFO_PRODUCT",
  );
});

test("a client version gives its interface number, and the tools take theirs from the addon TOC alone", () => {
  assert.equal(interfaceOf("1.60.1.71139"), 16001);
  assert.equal(interfaceOf("1.60.12.80000"), 16012);
  const [, toc] = /^## Interface: (?:\d+, *)*(\d+)\r?$/m.exec(
    readFileSync(join(repoRoot, "addon", "Tauracle", "Tauracle.toc"), "utf8"),
  );
  assert.equal(tocInterface(), Number(toc));
  const typed = readdirSync(join(repoRoot, "tools"), { recursive: true }).filter(
    (f) =>
      f.endsWith(".mjs") &&
      new RegExp(`\\b${toc}\\b`).test(readFileSync(join(repoRoot, "tools", f), "utf8")),
  );
  assert.deepEqual(typed, []);
});

test("currentBuild finds the local build key on wago and says whether it is wago's newest wowf build", async (t) => {
  const { wowRoot, web, calls } = sandbox(t);
  const build = await currentBuild({ wowRoot, web });
  assert.deepEqual(build.wago, {
    version: "1.60.1.71139",
    buildConfig: "11111111222222223333333344444444",
    createdAt: "2026-11-25 19:13:07",
    latest: true,
  });
  assert.deepEqual(calls, ["https://wago.tools/api/builds"]);
  await currentBuild({ wowRoot, web });
  assert.equal(calls.length, 1, "a second call the same day reads the cached build list");
});

test("currentBuild reports wago null when wago does not list the installed build key", async (t) => {
  const { wowRoot, web } = sandbox(t, { builds: { wowf: [BUILDS.wowf[1]] } });
  const build = await currentBuild({ wowRoot, web });
  assert.equal(build.version, "1.60.1.71139");
  assert.equal(build.wago, null);
});

test("buildChanged is true with no saved build or a different version or key, false for the same build", () => {
  const now = {
    product: "wowf",
    version: "1.60.1.71139",
    buildKey: "11111111222222223333333344444444",
  };
  assert.equal(buildChanged(now, null), true);
  assert.equal(buildChanged(now, { ...now }), false);
  assert.equal(buildChanged(now, { ...now, version: "1.60.1.71091" }), true);
  assert.equal(buildChanged(now, { ...now, buildKey: "55555555666666667777777788888888" }), true);
});

test("buildStatus compares with the saved state, then saves the current build for the next run", async (t) => {
  const { dir, wowRoot, web } = sandbox(t);
  const statePath = join(dir, "state", "build.json");
  const first = await buildStatus({ wowRoot, web, statePath });
  assert.equal(first.changed, true);
  assert.equal(first.previous, null);
  assert.equal(JSON.parse(readFileSync(statePath, "utf8")).version, "1.60.1.71139");
  const second = await buildStatus({ wowRoot, web, statePath });
  assert.equal(second.changed, false);
  assert.equal(second.previous.version, "1.60.1.71139");
});

test("refuses an option it does not have instead of ignoring it", () => {
  const script = join(repoRoot, "tools", "forever", "build.mjs");
  const run = spawnSync(process.execPath, [script, "--out", "elsewhere"], { encoding: "utf8" });
  assert.equal(run.status, 1);
  assert.match(
    run.stderr,
    /^build failed code=ERR_PARSE_ARGS_UNKNOWN_OPTION reason="Unknown option '--out'/,
  );
});
