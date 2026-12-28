import assert from "node:assert/strict";
import { chmodSync, existsSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { test } from "node:test";

import { runProcess } from "../tools/process.mjs";
import { branchMover } from "../tools/refresh/move-branch.mjs";
import { checkout } from "./refresh-git-sandbox.mjs";
import { commitOnMain } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";
import { skipIf } from "./skip-if.mjs";

const [EDITED, ACCENTED, GONE, ADDED, LATE] = [
  "tools/edited.mjs",
  "tools/é ü.mjs",
  "tools/gone.mjs",
  "tools/new/added.mjs",
  "zz/late.mjs",
];
const BEFORE = { [EDITED]: "// 1\n", [ACCENTED]: "// 1\n", [GONE]: "//\n", "zz/kept.mjs": "//\n" };
const AFTER = { [EDITED]: "// 2\n", [ACCENTED]: "// 2\n", [ADDED]: "//\n", [LATE]: "//\n" };
const PATHS = [...new Set([...Object.keys(BEFORE), ...Object.keys(AFTER)])];
const MOVES_FILES = /^read-tree -m -u [0-9a-f]{40} /;
const FAILED = { code: 128, stdout: "", stderr: "fatal: no space left on device" };

async function sandbox(t, onMove = () => undefined, onGit = (_box, _args, run) => run()) {
  const c = await checkout(t, {}, { files: BEFORE });
  const from = await c.head();
  for (const [path, text] of Object.entries(AFTER)) write(`${c.repo}/${path}`, text);
  rmSync(`${c.repo}/${GONE}`);
  await c.git("add", "-A");
  await c.git("commit", "-qm", "after");
  const to = await c.head();
  await c.git("reset", "-q", "--hard", from);
  const [halts, marks] = [[], []];
  const git = async (args, env) =>
    (MOVES_FILES.test(args.join(" ")) && (await onMove(c, args))) ||
    onGit(c, args, () => runProcess("git", ["-C", c.repo, ...args], { cwd: c.repo, env }));
  const ofGit = async (...args) => (await git(args)).stdout.trim();
  const moveBranch = branchMover({
    repo: c.repo,
    workBranch: "main",
    git,
    commitOf: (rev) => ofGit("rev-parse", "-q", "--verify", rev),
    headBranch: () => ofGit("symbolic-ref", "--short", "-q", "HEAD"),
    whyMoved: async (sha) => ((await c.head()) === sha ? null : "another commit"),
    offWork: (on) => `on ${on}`,
    noteMoving: async (moving) => marks.push([moving, await c.head()]),
    halt: (why) => halts.push(why),
    failTail: () => {},
  });
  const files = () =>
    Object.fromEntries(
      PATHS.filter((path) => existsSync(`${c.repo}/${path}`)).map((path) => [
        path,
        readFileSync(`${c.repo}/${path}`, "utf8"),
      ]),
    );
  return { ...c, from, to, halts, marks, moveBranch, files };
}

const assertBack = async (c, moved) => {
  assert.notEqual(moved.code, 0);
  assert.equal(moved.left, false, c.halts.join("\n"));
  assert.deepEqual([await c.head(), await c.git("status", "--porcelain")], [c.from, ""]);
  assert.deepEqual(c.files(), BEFORE);
  assert.ok(!existsSync(`${c.repo}/tools/new`), "no empty folder is left");
  assert.deepEqual(c.halts, []);
  assert.deepEqual(c.marks.at(-1), [undefined, c.from], "the mark goes once the files are back");
};

test("a whole move is noted before the branch moves, and the note goes after it", async (t) => {
  const c = await sandbox(t);
  const { from, to } = c;
  const moved = await c.moveBranch(from, to);
  assert.deepEqual([moved.code, moved.left, await c.head()], [0, false, to]);
  assert.equal(await c.git("status", "--porcelain"), "");
  assert.deepEqual(c.files(), { "zz/kept.mjs": "//\n", ...AFTER });
  assert.deepEqual(c.marks, [
    [{ from, to }, from],
    [undefined, to],
  ]);
});

test(
  "files git moved before it failed on a folder it cannot write to are put back",
  skipIf((process.platform === "win32" || process.getuid?.() === 0) && "no folder refuses a write"),
  async (t) => {
    let changed;
    const c = await sandbox(t, async (box, args) => {
      chmodSync(`${box.repo}/zz`, 0o555);
      const { env } = process;
      const index = `${box.repo}/.git/index.lock`;
      const r = await runProcess("git", ["-C", box.repo, ...args], {
        cwd: box.repo,
        env: { ...env, GIT_INDEX_FILE: index },
      });
      chmodSync(`${box.repo}/zz`, 0o755);
      changed = readFileSync(`${box.repo}/${EDITED}`, "utf8");
      return r;
    });
    const moved = await c.moveBranch(c.from, c.to);
    assert.equal(changed, "// 2\n", "git had moved some files when it failed");
    await assertBack(c, moved);
  },
);

test("files git removed, wrote and never reached before it failed are all as they were", async (t) => {
  const c = await sandbox(t, ({ repo }) => {
    for (const path of [GONE, ACCENTED]) rmSync(`${repo}/${path}`);
    for (const path of [EDITED, ADDED]) write(`${repo}/${path}`, AFTER[path]);
    return FAILED;
  });
  await assertBack(c, await c.moveBranch(c.from, c.to));
});

test("a move git calls done while a file is still the old one is taken back", async (t) => {
  const c = await sandbox(t, ({ repo }) => {
    write(`${repo}/${EDITED}`, AFTER[EDITED]);
    return { code: 0, stdout: "", stderr: "" };
  });
  await assertBack(c, await c.moveBranch(c.from, c.to));
});

test("an edit made here during a failed move stays, and the move is left noted and stops the run", async (t) => {
  const mine = "// an edit of the owner\n";
  const c = await sandbox(t, ({ repo }) => {
    rmSync(`${repo}/${GONE}`);
    write(`${repo}/${EDITED}`, mine);
    return FAILED;
  });
  const { from, to } = c;
  const moved = await c.moveBranch(from, to);
  assert.deepEqual([moved.left, await c.head()], [true, from]);
  assert.deepEqual(c.files(), { ...BEFORE, [EDITED]: mine });
  assert.match(c.halts.join("\n"), /moved only in part from \w{7} to \w{7}/);
  assert.deepEqual(c.marks, [[{ from, to }, from]]);
});

test("an edit staged here that the move does not touch outlives a failed one", async (t) => {
  const c = await sandbox(t, ({ repo }) => {
    write(`${repo}/${EDITED}`, AFTER[EDITED]);
    return FAILED;
  });
  write(`${c.repo}/zz/kept.mjs`, "// staged\n");
  await c.git("add", "zz/kept.mjs");
  const moved = await c.moveBranch(c.from, c.to);
  assert.equal(moved.left, false, c.halts.join("\n"));
  assert.equal(await c.git("status", "--porcelain"), "M  zz/kept.mjs");
  assert.deepEqual(c.files(), { ...BEFORE, "zz/kept.mjs": "// staged\n" });
});

const MINE = "// an edit of the owner\n";
for (const [name, command, path] of [
  ["a file to put back was looked at", "hash-object", EDITED],
  ["a file to put back was copied out", "checkout-index", EDITED],
  ["a file to remove was looked at", "hash-object", ADDED],
])
  test(`an edit made here right after ${name} stays, and the move is left noted`, async (t) => {
    let isEdited = false;
    const c = await sandbox(
      t,
      ({ repo }) => {
        for (const moved of [EDITED, ADDED]) write(`${repo}/${moved}`, AFTER[moved]);
        return FAILED;
      },
      async ({ repo }, args, run) => {
        const r = await run();
        if (!isEdited && args[0] === command && args.includes(path)) {
          isEdited = true;
          write(`${repo}/${path}`, MINE);
        }
        return r;
      },
    );
    const { from, to } = c;
    const moved = await c.moveBranch(from, to);
    assert.deepEqual([isEdited, moved.left, await c.head()], [true, true, from]);
    assert.deepEqual(c.files(), { ...BEFORE, [path]: MINE });
    assert.deepEqual(c.marks, [[{ from, to }, from]]);
    assert.equal(c.halts.length, 1);
    assert.deepEqual(
      readdirSync(`${c.repo}/.git`).filter((f) => f.startsWith("tauracle-restore-")),
      [],
    );
  });

const STOPPED = { code: 1, stdout: "", stderr: "stopped after its time limit" };
const isMoveOfRef = (args) => args[0] === "update-ref";

test("a branch that moved although its command failed is moved back", async (t) => {
  let isStopped = false;
  const c = await sandbox(t, undefined, async (_box, args, run) => {
    const r = await run();
    if (!isMoveOfRef(args) || isStopped) return r;
    isStopped = true;
    return STOPPED;
  });
  await assertBack(c, await c.moveBranch(c.from, c.to));
  assert.ok(isStopped);
});

test("a branch that did not move when its command failed leaves nothing to undo", async (t) => {
  let tries = 0;
  const c = await sandbox(t, undefined, (_box, args, run) => {
    if (!isMoveOfRef(args)) return run();
    tries += 1;
    return STOPPED;
  });
  await assertBack(c, await c.moveBranch(c.from, c.to));
  assert.equal(tries, 1);
});

for (const [name, onFirst, at] of [
  ["moved, and cannot be moved back,", (_box, run) => run(), (c) => c.to],
  ["is at another commit", (box) => commitOnMain(box), (c) => c.git("rev-parse", "HEAD")],
  ["cannot be read", () => {}, (c) => c.from],
])
  test(`a branch that ${name} after its command failed keeps the move noted and stops the run`, async (t) => {
    let tries = 0;
    const c = await sandbox(t, undefined, async (box, args, run) => {
      if (tries === 1 && args[0] === "rev-parse" && name === "cannot be read") return FAILED;
      if (!isMoveOfRef(args)) return run();
      tries += 1;
      if (tries === 1) await onFirst(box, run);
      return STOPPED;
    });
    const { from, to } = c;
    const moved = await c.moveBranch(from, to);
    assert.deepEqual([moved.left, tries, await c.head()], [true, 2, await at(c)]);
    assert.deepEqual(c.marks, [[{ from, to }, from]]);
    assert.match(c.halts.join("\n"), /moved only in part from \w{7} to \w{7}/);
    assert.deepEqual(c.files(), BEFORE);
  });
