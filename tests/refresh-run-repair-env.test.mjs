import assert from "node:assert/strict";
import { basename } from "node:path";
import { test } from "node:test";

import { checkout, repairable } from "./refresh-git-sandbox.mjs";

const SECRETS = {
  TAUR_TEST_API_KEY: "canary",
  ANTHROPIC_API_KEY: "canary",
  TAURACLE_RUN_LOCK: "canary",
  TAUR_TEST_PLAIN_NAME: "canary",
};

test("the build scripts and tests a repair changed run without this process's secrets before its review", async (t) => {
  const before = { ...process.env };
  t.after(() => {
    for (const key of Object.keys(SECRETS))
      if (key in before) process.env[key] = before[key];
      else delete process.env[key];
  });
  Object.assign(process.env, SECRETS);
  const runs = [];
  const does = {
    ...repairable(),
    onRun: (file, args, { cwd, env }) => {
      if ([process.execPath, "npm"].includes(file))
        runs.push({ step: basename(args[0]), cwd, env });
    },
  };
  const c = await checkout(t, does);
  const { log } = await c.night("2026-12-04");
  const unreviewed = runs.filter((r) => r.cwd !== c.repo);
  assert.deepEqual(
    unreviewed.map((r) => r.step),
    ["data.mjs", "plan.mjs", "route.mjs", "route.mjs", "test"],
    log,
  );
  for (const { step, env } of unreviewed) {
    assert.ok(env, `${step} gets an environment of its own`);
    assert.ok(!Object.values(env).includes("canary"), step);
    assert.equal(env.GH_TOKEN, "none", step);
  }
  const trusted = runs.filter((r) => r.cwd === c.repo);
  assert.ok(trusted.length && trusted.every((r) => r.env === undefined), "the rest is unchanged");
});
