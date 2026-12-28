import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { runRefresh } from "../tools/refresh-run.mjs";
import { baseDeps, refreshCheckout, stepName, write } from "./refresh-sandbox.mjs";

function sandbox(
  t,
  { store = true, game = false, compileFails = false, testFails = false, old = true } = {},
) {
  const { dir, ctx } = refreshCheckout(t, "tauracle-rund-");
  if (store) write(join(dir, "data", "forever", "store", "zone.jsonl"), "");
  if (old) write(join(dir, "addon", "Tauracle_Data", "Zones.lua"), "old");
  if (old) write(join(dir, "addon", "Tauracle_Data", "Quests.lua"), "kept");
  const calls = [];
  const deps = {
    ...baseDeps(ctx),
    gameRunning: () => game,
    findClaudePath: async () => null,
    run: async (file, args, opts = {}) => {
      const step = stepName(file, args);
      calls.push({ step, args, cwd: opts.cwd });
      if (step === "data.mjs") {
        if (compileFails) return { code: 1, stdout: "", stderr: "[data] failed boom" };
        write(join(args[args.indexOf("--out") + 1], "Tauracle_Data", "Zones.lua"), "new");
        return { code: 0, stdout: "", stderr: "[data] done Tauracle_Data bytes=3" };
      }
      if (step === "npm test" && opts.cwd === dir && testFails) {
        return {
          code: 1,
          stdout: "",
          stderr: readFileSync(join(dir, "addon", "Tauracle_Data", "Zones.lua"), "utf8"),
        };
      }
      return {
        code: 0,
        stdout: step.startsWith("git symbolic-ref")
          ? "main\n"
          : step.startsWith("gh issue list")
            ? "[]"
            : "",
        stderr: "",
      };
    },
  };
  return { dir, deps, calls };
}

const zones = (dir) => readFileSync(join(dir, "addon", "Tauracle_Data", "Zones.lua"), "utf8");

test("a clean compile and test release the new build, keep the files the compile left as they were, and leave no previous copy", async (t) => {
  const { dir, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  const data = calls.find((c) => c.step === "data.mjs");
  assert.deepEqual(data.args, [
    join(dir, "tools", "data.mjs"),
    "--out",
    join(dir, "data", "forever", "release"),
  ]);
  const at = calls.indexOf(data);
  assert.deepEqual(
    calls.slice(calls.findIndex((c) => c.step === "forever.mjs") + 1, at).map((c) => c.args[2]),
    ["status", "rev-parse", "symbolic-ref"],
    "the commit the build is made on is read before it, and the branch last",
  );
  const aggregate = calls.findIndex(
    (c, i) => i > calls.indexOf(data) && c.step === "route.mjs" && c.args.includes("--aggregate"),
  );
  assert.ok(
    aggregate > calls.indexOf(data) && aggregate < calls.findIndex((c) => c.step === "npm test"),
    "Aggregate.lua is rebuilt from the day's quest data before the release is tested",
  );
  assert.equal(zones(dir), "new");
  assert.equal(readFileSync(join(dir, "addon", "Tauracle_Data", "Quests.lua"), "utf8"), "kept");
  assert.ok(!existsSync(join(dir, "addon", "Tauracle_Data.prev")));
  assert.ok(!existsSync(join(dir, "data", "forever", "last-good")));
  assert.ok(lines.some((l) => / data released Tauracle_Data, plan and routes$/.test(l)));
  assert.ok(lines.includes("  [data] done Tauracle_Data bytes=3"));
});

test("tests failing on the new build put the last good build back", async (t) => {
  const { dir, deps } = sandbox(t, { testFails: true });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.equal(zones(dir), "old");
  assert.ok(!existsSync(join(dir, "addon", "Tauracle_Data.prev")));
  assert.ok(
    lines.some((l) =>
      / data failed: tests fail on the new build; the last good build is back$/.test(l),
    ),
  );
});

test("a failed compile leaves the live build untouched", async (t) => {
  const { dir, deps, calls } = sandbox(t, { compileFails: true });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.equal(zones(dir), "old");
  assert.ok(!calls.some((c) => c.step === "npm test"));
  assert.ok(lines.some((l) => / data failed: the last good Tauracle_Data stays$/.test(l)));
});

test("the first release, with no earlier build, still lands", async (t) => {
  const { dir, deps } = sandbox(t, { old: false });
  assert.equal((await runRefresh(deps)).code, 0);
  assert.equal(zones(dir), "new");
});

test("no store or a running game skips the step", async (t) => {
  for (const [opts, why] of [
    [{ store: false }, /data skipped: no data\/forever\/store$/],
    [{ game: true }, /data skipped: Wow\.exe is running/],
  ]) {
    const { dir, deps, calls } = sandbox(t, opts);
    const { lines } = await runRefresh(deps);
    assert.ok(!calls.some((c) => c.step === "data.mjs"));
    assert.equal(zones(dir), "old");
    assert.ok(lines.some((l) => why.test(l)));
  }
});
