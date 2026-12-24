import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { pidAlive } from "../tools/forever/lib/runlock.mjs";
import { runProcess } from "../tools/process.mjs";
import { tempDir } from "./temp-dir.mjs";

const node = (source, options) => runProcess(process.execPath, ["-e", source], options);

test("a process past its time limit ends with everything it started, and the caller goes on", async (t) => {
  const pidFile = join(tempDir(t, "taur-process-"), "pid");
  const grandchild = `require('fs').writeFileSync(${JSON.stringify(pidFile)}, String(process.pid)); setTimeout(() => {}, 60000)`;
  const started = Date.now();
  const r = await node(
    `console.log('so far'); require('child_process').spawn(process.execPath, ['-e', ${JSON.stringify(grandchild)}], { stdio: 'inherit' }); setTimeout(() => {}, 60000)`,
    { timeout: 3000 },
  );
  assert.ok(
    Date.now() - started < 20000,
    "the grandchild holding the output does not keep the run waiting",
  );
  assert.notEqual(r.code, 0);
  assert.equal(r.stdout.trim(), "so far", "what it said before is kept");
  assert.match(r.stderr, /stopped after its time limit of 3 s/);
  assert.ok(existsSync(pidFile));
  const pid = Number(readFileSync(pidFile, "utf8"));
  for (let i = 0; pidAlive(pid) && i < 50; i += 1)
    await new Promise((done) => setTimeout(done, 100));
  assert.ok(!pidAlive(pid));
});

test("a process gets an ended input and no login prompt, and its exit code and output come back", async () => {
  const r = await node(
    "process.stdin.on('data', () => {}).on('end', () => { console.log(process.env.GIT_TERMINAL_PROMPT, process.env.GCM_INTERACTIVE, process.env.GH_PROMPT_DISABLED); console.error('why'); process.exit(3); })",
    { timeout: 20000 },
  );
  assert.deepEqual([r.code, r.stdout.trim(), r.stderr.trim()], [3, "0 never 1", "why"]);
});

test("a process given its own environment still finds the programs on the path", async () => {
  const r = await runProcess("git", ["--version"], { env: { ...process.env } });
  assert.match(r.stdout, /^git version/);
});

test("a program that is not there is a failure that never started", async () => {
  const r = await runProcess("no-such-program-here", []);
  assert.equal(r.started, false);
  assert.notEqual(r.code, 0);
  assert.match(r.stderr, /ENOENT/);
});
