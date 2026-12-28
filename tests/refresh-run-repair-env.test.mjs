import assert from "node:assert/strict";
import { chmodSync, existsSync, readdirSync, readFileSync } from "node:fs";
import { basename } from "node:path";
import { test } from "node:test";

import { checkout, failing, OK, repairable, repairV1 } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const SECRETS = {
  TAUR_TEST_API_KEY: "canary",
  ANTHROPIC_API_KEY: "canary",
  TAURACLE_RUN_LOCK: "canary",
  TAUR_TEST_PLAIN_NAME: "canary",
};

const setSecrets = (t) => {
  const before = { ...process.env };
  t.after(() => {
    for (const key of Object.keys(SECRETS))
      if (key in before) process.env[key] = before[key];
      else delete process.env[key];
  });
  Object.assign(process.env, SECRETS);
};

test("the build scripts and tests a repair changed run without this process's secrets before its review", async (t) => {
  setSecrets(t);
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

const LANE_HOOK = [
  "#!/bin/sh",
  'env > "$(dirname "$0")/env-$(basename "$PWD")"',
  "if [ -e lefthook.yml ]; then sh ./lefthook.yml; fi",
  "",
].join("\n");
const CHECKOUT_HOOK = '#!/bin/sh\nenv > "$(dirname "$0")/made-$(basename "$PWD")"\n';
const hookEnvs = (c) =>
  readdirSync(`${c.base}/hooks`)
    .filter((name) => name.startsWith("env-") && name.includes("-repair"))
    .map((name) => readFileSync(`${c.base}/hooks/${name}`, "utf8"));
const assertBare = (c, log) => {
  const envs = hookEnvs(c);
  assert.equal(envs.length, 1, log);
  assert.doesNotMatch(envs[0], /canary/);
  assert.match(envs[0], /^GH_TOKEN=none$/m);
};
const lanesOf = async (c) =>
  (await c.git("worktree", "list", "--porcelain")).match(/^worktree .+$/gm).slice(1);

const isLifecycle = (args) => args[2] === "worktree" && ["add", "remove"].includes(args[3]);
const watchLane =
  (envs) =>
  (file, args, { env }) => {
    if (file !== "git") return;
    if (isLifecycle(args) && args.some((a) => a.endsWith("-repair")))
      envs.push([`worktree ${args[3]}`, env]);
    else if (args[1].endsWith("-repair")) envs.push([args[2], env]);
  };
const assertUntrusted = (envs, ...commands) => {
  for (const wanted of commands)
    assert.ok(
      envs.some(([command]) => command === wanted),
      `git ${wanted} ran`,
    );
  for (const [command, env] of envs) {
    assert.ok(env, `git ${command} gets an environment of its own`);
    assert.ok(!Object.values(env).includes("canary"), command);
    assert.equal(env.GH_TOKEN, "none", command);
  }
};
const watchCheckouts = (c) => {
  write(`${c.base}/hooks/post-checkout`, CHECKOUT_HOOK);
  chmodSync(`${c.base}/hooks/post-checkout`, 0o755);
};

test("the hooks of a repair's commit, and every git call in its worktree, run without this process's secrets", async (t) => {
  setSecrets(t);
  const envs = [];
  const does = { ...repairable(), onRun: watchLane(envs) };
  const c = await checkout(t, does, { hook: LANE_HOOK });
  watchCheckouts(c);
  const { log } = await c.night("2026-12-04");
  assert.equal(await c.onMain("tools/route.mjs"), "// v1", log);
  assertBare(c, log);
  assertUntrusted(envs, "worktree add", "commit", "worktree remove");
  const made = readdirSync(`${c.base}/hooks`).filter((n) => /^made-.*-repair$/.test(n));
  assert.equal(made.length, 1, "the hook of the new worktree ran");
  assert.doesNotMatch(readFileSync(`${c.base}/hooks/${made[0]}`, "utf8"), /canary/);
});

test("a repair that changes the hooks' settings is refused before they run, tonight and when the next run finds its worktree", async (t) => {
  const does = {
    npm: (main) => (main ? failing("T one") : OK),
    repair: (lane) => {
      repairV1(lane);
      write(`${lane}/lefthook.yml`, `echo ran > "${c.base}/ran"\n`);
    },
  };
  const c = await checkout(t, does, { hook: LANE_HOOK });
  const first = await c.night("2026-12-04");
  assert.ok(
    first.said(/ repair failed: it changes lefthook\.yml, which no repair may; /),
    first.log,
  );
  const lane = await lanesOf(c);
  assert.equal(lane.length, 1, "its work is kept");
  assert.deepEqual([existsSync(`${c.base}/ran`), hookEnvs(c), c.pulls], [false, [], []]);
  Object.assign(does, { npm: undefined });
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 1);
  assert.match(second.issue, /it changes lefthook\.yml, which no repair may; look at it/);
  assert.deepEqual([existsSync(`${c.base}/ran`), hookEnvs(c)], [false, []], second.log);
  assert.deepEqual(await lanesOf(c), lane);
});

test("a repair a cut-off run left is committed on its branch without this process's secrets", async (t) => {
  setSecrets(t);
  const envs = [];
  const c = await checkout(t, { onRun: watchLane(envs) }, { hook: LANE_HOOK });
  const branch = "refresh/2026-12-03-repair";
  const lane = `${c.repo}-refresh-2026-12-03-repair`;
  await c.git("worktree", "add", "-q", "-b", branch, lane);
  repairV1(lane);
  const { log } = await c.night("2026-12-04");
  assert.equal(await c.git("show", `${branch}:tools/route.mjs`), "// v1", log);
  assert.deepEqual(await lanesOf(c), []);
  assertBare(c, log);
  assertUntrusted(envs, "status", "commit", "worktree remove");
});
