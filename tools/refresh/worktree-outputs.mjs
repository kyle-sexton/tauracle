import { basename, resolve } from "node:path";

import { changeLockedIndex, refusal, withScratchIndex } from "./index-lock.mjs";
import { holdsSinceHead } from "./known-holds.mjs";
import {
  hasPlainFile,
  readPlainFile,
  removePlainFile,
  sameBytes,
  writePlainFile,
} from "./plain-files.mjs";

const UNMERGED = /^(?:U.|.U|AA|DD)$/;
const STAGED_WHOLE = /^[^?!] $/;
const STAGED_DELETION = /^D/;
const STAGED_IN_PART = /^[^ ?!][^ ]$/;
const PLAIN_MODE = /^100/;
const NO_HOLDS = { added: [], removed: [] };

export async function commitPaths(gitIn, cwd, paths, messages) {
  const added = await gitIn(cwd, ["add", "--", ...paths]);
  return added.code
    ? added
    : gitIn(cwd, ["commit", ...messages.flatMap((m) => ["-m", m]), "--", ...paths]);
}

const differing = (a, b, isSame) =>
  [...new Set([...a.keys(), ...b.keys()])].filter((path) => !isSame(a.get(path), b.get(path)));
const changedPaths = (a, b) => [
  ...differing(a.files, b.files, sameBytes),
  ...differing(a.index, b.index, Object.is),
];

function copyFiles(files, to) {
  for (const [path, bytes] of files)
    if (bytes) writePlainFile(to, path, bytes);
    else removePlainFile(to, path);
}

const listed = (r) => r.stdout.split("\0").filter(Boolean);
const pathOf = (entry) => entry.slice(entry.indexOf("\t") + 1);
const literally = (paths) => paths.map((path) => `:(literal)${path}`);
const isIn = (path, place) => path === place || path.startsWith(`${place}/`);

const outputsMessage = (paths, date) =>
  paths.length === 1 && paths[0] === "data/overrides"
    ? `chore(consensus): quest overrides ${date}`
    : `chore(forever): ${paths.map((p) => basename(p)).join(" and ")} ${date}`;

export function worktreeOutputs({
  repo,
  workBranch,
  gitIn,
  commitOf,
  lanes: { openLane, dropWorktree, removeLane },
  headBranch,
  offWork,
  day,
  log,
  fail,
  failTail,
  halt,
  heldBranches,
  knownDir,
  knownLists,
}) {
  const git = (args) => gitIn(repo, args);
  const WORK_REF = `refs/heads/${workBranch}`;
  const namesOf = (paths) => paths.join(" and ");
  const generatedIn = (paths) => paths.flatMap((path) => (path === knownDir ? knownLists : [path]));

  const refuse = (step, why, r) => {
    log(step, `failed: ${why}`);
    if (r) failTail(r);
    fail(step);
  };
  const gitOrThrow = async (cwd, args, env) => {
    const r = await gitIn(cwd, args, env);
    if (r.code) throw new Error(`git ${args[0]} exit=${r.code} ${r.stderr}`.trim());
    return r;
  };

  const changesIn = async (cwd, paths, ...flags) => {
    const status = ["status", "--porcelain", "-z", "--untracked-files=all", "--no-renames"];
    return listed(await gitOrThrow(cwd, [...status, ...flags, "--", ...generatedIn(paths)])).map(
      (entry) => ({
        state: entry.slice(0, 2),
        path: entry.slice(3),
      }),
    );
  };

  const contentsOf = async (paths, changes) => {
    const unmerged = changes.find((c) => UNMERGED.test(c.state));
    if (unmerged) throw new Error(`${unmerged.path} is not merged`);
    const replaced = changes.find(
      (c) => STAGED_DELETION.test(c.state) && hasPlainFile(repo, c.path),
    );
    if (replaced)
      throw new Error(`${replaced.path} is staged as deleted, yet a file is in its place`);
    const inPart = changes.find((c) => STAGED_IN_PART.test(c.state));
    if (inPart) throw new Error(`${inPart.path} is staged, yet differs from the file here`);
    const files = new Map(changes.map(({ path }) => [path, readPlainFile(repo, path)]));
    const list = ["ls-files", "--stage", "-z", "--", ...generatedIn(paths)];
    const staged = listed(await gitOrThrow(repo, list));
    return { files, index: new Map(staged.map((entry) => [pathOf(entry), entry])) };
  };

  const snapshotOutputs = async (paths) => {
    if (!paths.length) return { paths };
    const start = { branch: await headBranch(), head: await commitOf("HEAD"), paths, scope: paths };
    let changes;
    try {
      changes = await changesIn(repo, paths);
      const isChanged = (place) => changes.some(({ path }) => isIn(path, place));
      const contents = await contentsOf(paths, changes);
      return { ...start, ...contents, changes, paths: paths.filter(isChanged) };
    } catch (error) {
      return { ...start, changes, why: error.message };
    }
  };

  const changedSince = async (start) => {
    const { scope } = start;
    if (start.why) return start.why;
    const on = await headBranch();
    if (on !== workBranch) return offWork(on);
    if ((await commitOf("HEAD")) !== start.head) return `${workBranch} here has another commit now`;
    try {
      const changed = changedPaths(start, await contentsOf(scope, await changesIn(repo, scope)));
      const places = scope.filter((place) => changed.some((path) => isIn(path, place)));
      return changed.length ? `${namesOf(places)} changed here meanwhile` : null;
    } catch (error) {
      return `${namesOf(start.paths)} changed here meanwhile: ${error.message}`;
    }
  };

  const filesBetween = async (base, tree, ...only) =>
    listed(
      await gitOrThrow(repo, [
        ...["diff", "--name-only", "-z", "--no-renames", base, tree],
        ...["--", ...literally(only)],
      ]),
    );
  const holdsAll = async ({ worktree }, { files }) => {
    const changes = await changesIn(worktree, literally([...files.keys()]), "--ignored");
    return (
      changes.every((c) => STAGED_WHOLE.test(c.state)) &&
      [...files].every(([path, bytes]) => sameBytes(bytes, readPlainFile(worktree, path)))
    );
  };
  const blobsBetween = async (base, tree) => {
    const flags = ["--raw", "-z", "--no-abbrev", "--no-renames"];
    const fields = listed(await gitOrThrow(repo, ["diff", ...flags, base, tree, "--"]));
    const blobs = new Map();
    for (let i = 0; i + 1 < fields.length; i += 2) {
      const [, mode, , blob, state] = fields[i].split(" ");
      blobs.set(fields[i + 1], { blob: state === "D" ? null : blob, mode });
    }
    return blobs;
  };
  const blobsOf = async ({ worktree }, files) => {
    const paths = [...files.keys()].filter((path) => files.get(path));
    if (!paths.length) return new Map();
    const { stdout } = await gitOrThrow(worktree, ["hash-object", "--", ...paths]);
    const blobs = stdout.trim().split(/\r?\n/);
    return new Map(paths.map((path, i) => [path, blobs[i]]));
  };
  const holdsOnly = async (lane, tree, { head, files }) => {
    const committed = await blobsBetween(head, tree);
    const blobs = await blobsOf(lane, files);
    const isAsHere = (path) => {
      const { blob, mode } = committed.get(path) ?? {};
      return files.get(path) ? blob === blobs.get(path) && PLAIN_MODE.test(mode) : blob === null;
    };
    return committed.size === files.size && [...files.keys()].every(isAsHere);
  };

  const carry = async (step, suffix, start) => {
    const names = namesOf(start.paths);
    const left = `${names} stays uncommitted`;
    const changed = await changedSince(start);
    if (changed) {
      refuse(step, `${changed}; ${left}`);
      return null;
    }
    const lane = await openLane(suffix, workBranch);
    if (lane.code) {
      refuse(step, `${lane.branch} has no worktree (exit=${lane.code}); ${left}`);
      return null;
    }
    let tip = "";
    const discard = (why, r) => {
      refuse(step, `${why}; ${left}`, r);
      return removeLane(lane, tip || lane.base, { force: true });
    };
    try {
      copyFiles(start.files, lane.worktree);
      const files = literally([...start.files.keys()]);
      const message = outputsMessage(start.paths, day());
      const commit = await commitPaths(gitIn, lane.worktree, files, [message]);
      if (!commit.code) tip = await commitOf(`refs/heads/${lane.branch}`);
      const tree = tip || (await gitOrThrow(lane.worktree, ["write-tree"])).stdout.trim();
      const whole = await holdsAll(lane, start);
      if (whole && (await holdsOnly(lane, tree, start)))
        return { lane, commit, tip, tree, discard };
      await discard(
        `${lane.branch} ${whole ? "does not change exactly" : "does not hold"} ${names} as here`,
        commit,
      );
    } catch (error) {
      await discard(`${lane.branch} has no whole copy: ${error.message}`);
    }
    return null;
  };

  const changeIndex = async (start, tree, change, undo) => {
    const index = await git(["rev-parse", "--git-path", "index"]);
    if (index.code) return index;
    const changeLocked = async (env) => {
      const why = await changedSince(start);
      if (why) return refusal(why);
      const locked = (args) => gitIn(repo, args, env);
      const changed = [...start.files.keys()];
      const places = start.paths.flatMap((place) =>
        place === knownDir ? changed.filter((path) => isIn(path, place)) : [place],
      );
      const set = await locked(["restore", `--source=${tree}`, "--staged", "--", ...places]);
      if (set.code) return set;
      await locked(["update-index", "-q", "--refresh"]);
      return change(locked);
    };
    return changeLockedIndex(resolve(repo, index.stdout.trim()), changeLocked, undo);
  };
  const land = (start, tip) => {
    let moved = false;
    const move = async () => {
      const r = await git(["update-ref", WORK_REF, tip, start.head]);
      moved = !r.code;
      if (!moved) return r;
      const on = await headBranch();
      return on === workBranch ? r : refusal(offWork(on));
    };
    const moveBack = async () => {
      if (!moved) return;
      const back = await git(["update-ref", WORK_REF, start.head, tip]);
      if (!back.code) return;
      failTail(back);
      halt(
        `${workBranch} in the main checkout took in ${tip.slice(0, 7)} but its index did not, and ${workBranch} could not be moved back (exit=${back.code}); nothing more is built, merged or published in this run. If ${workBranch} is still at that commit, \`git update-ref ${WORK_REF} ${start.head} ${tip}\` there moves it back.`,
      );
    };
    return changeIndex(start, tip, move, moveBack);
  };

  const keepBranch = async (lane) => {
    heldBranches.push(lane.branch);
    await dropWorktree(lane);
  };

  const commitOutputs = async (start) => {
    const names = namesOf(start.paths);
    if (start.branch !== workBranch) {
      log("consensus", `waits: ${offWork(start.branch)}; ${names} stays uncommitted`);
      return null;
    }
    const carried = await carry("consensus", "-outputs", start);
    if (!carried) return null;
    const { lane, commit, tip, discard } = carried;
    if (commit.code) {
      await discard(`commit exit=${commit.code}`, commit);
      return null;
    }
    const landed = await land(start, tip);
    if (landed.code) {
      refuse(
        "consensus",
        `${workBranch} does not take ${lane.branch} in; ${names} stays as it is here, and what was tested is on ${lane.branch}`,
        landed,
      );
      await keepBranch(lane);
      return null;
    }
    await removeLane(lane, tip);
    log("consensus", `committed ${names} on ${workBranch}`);
    return tip;
  };

  const holdOutputs = async (start) => {
    const names = namesOf(start.paths);
    if (start.branch !== workBranch) {
      log("hold", `skipped: ${offWork(start.branch)}; ${names} stays uncommitted`);
      return null;
    }
    const carried = await carry("hold", "-data", start);
    if (!carried) return null;
    const { lane, commit, tip, tree } = carried;
    if (commit.code)
      refuse(
        "hold",
        `${names} not committed on ${lane.branch} (exit=${commit.code}); the change stays in ${lane.worktree}`,
        commit,
      );
    const cleared = await changeIndex(start, tree, (locked) =>
      locked(["read-tree", "-m", "-u", tree, start.head]),
    );
    if (cleared.code)
      refuse("hold", `${names} stays changed in this checkout (exit=${cleared.code})`, cleared);
    if (commit.code) return null;
    await keepBranch(lane);
    if (cleared.code) return null;
    log(
      "hold",
      `${names} committed on ${lane.branch}; ${workBranch} keeps its last tested outputs`,
    );
    return { branch: lane.branch, sha: tip, baseSha: start.head, files: [...start.files.keys()] };
  };

  const putBack = (sha, files, head) =>
    withScratchIndex(async (env) => {
      const scratch = (args) => gitOrThrow(repo, args, env);
      await scratch(["read-tree", head]);
      const tracked = listed(await scratch(["ls-files", "-z", "--", ...literally(files)]));
      await scratch(["restore", `--source=${sha}`, "--staged", "--", ...literally(files)]);
      const tree = (await scratch(["write-tree"])).stdout.trim();
      await scratch(["read-tree", head]);
      await gitIn(repo, ["update-index", "-q", "--refresh"], env);
      const deleted = tracked.find((path) => !hasPlainFile(repo, path));
      return deleted
        ? refusal(`${deleted} was deleted here meanwhile`)
        : gitIn(repo, ["read-tree", "-m", "-u", head, tree], env);
    });
  const whyNotPutBack = async ({ baseSha, files }, paths, head) => {
    const changed = [
      ...(await changesIn(repo, paths)),
      ...(await changesIn(repo, literally(files), "--ignored")),
    ];
    if (changed.length) return `${changed[0].path} changed here meanwhile`;
    if ((await git(["merge-base", "--is-ancestor", baseSha, head])).code)
      return `${workBranch} here no longer holds ${baseSha.slice(0, 7)}`;
    const both = await filesBetween(baseSha, head, ...files);
    if (both.length) return `${namesOf(both)} changed on ${workBranch} too`;
    const ignored = await git(["check-ignore", "--", ...files]);
    return ignored.code === 1 ? null : `git ignores ${ignored.stdout.trim()} here now`;
  };
  const takeHeldBack = async (held, paths) => {
    const on = await headBranch();
    if (on !== workBranch) return refusal(offWork(on));
    try {
      const head = await commitOf("HEAD");
      const why = await whyNotPutBack(held, paths, head);
      return why ? refusal(why) : await putBack(held.sha, held.files, head);
    } catch (error) {
      return refusal(error.message);
    }
  };

  const knownBefore = async () => {
    let dirty;
    try {
      const changes = await changesIn(repo, [knownDir]);
      if (!changes.length) return {};
      dirty = `${changes[0].path} was changed here before the audit`;
      await contentsOf([knownDir], changes);
      return { dirty };
    } catch ({ message }) {
      return { dirty: dirty ?? message, unsafe: message };
    }
  };
  const whyKnownStays = async () => {
    try {
      const [changed] = await changesIn(repo, [knownDir]);
      return changed ? `${changed.path} changed here during the audit` : null;
    } catch ({ message }) {
      return message;
    }
  };
  const logKnownStays = (why) => {
    if (why) log("audit", `failed: ${knownDir} is not put back: ${why}`);
  };

  const notCompared = (why) => ({
    ...NO_HOLDS,
    unread: `the known lists are not compared: ${why}`,
  });
  const holdsIn = async ({ why, head, changes, files }) => {
    const known = changes?.filter(({ path }) => isIn(path, knownDir));
    if (known?.length === 0) return NO_HOLDS;
    try {
      if (why) throw new Error(why);
      return await holdsSinceHead({
        changes: known,
        fileInHead: async (path) => (await gitOrThrow(repo, ["show", `${head}:${path}`])).stdout,
        fileHere: (path) => files.get(path),
      });
    } catch (error) {
      return notCompared(error.message);
    }
  };

  const withKnownHolds = async (paths, audit) => {
    const { dirty, unsafe } = audit ? await knownBefore() : {};
    const withKnown = [...new Set([...paths, knownDir])];
    if (unsafe) {
      logKnownStays(dirty);
      const holds = notCompared(`${unsafe}; the audit does not run on them`);
      return { start: await snapshotOutputs(withKnown), holds };
    }
    const broke = audit ? await audit() : null;
    if (broke) {
      logKnownStays(dirty ?? (await whyKnownStays()));
      const start = await snapshotOutputs(paths.filter((path) => path !== knownDir));
      return { start, holds: { ...NO_HOLDS, broke } };
    }
    const start = await snapshotOutputs(withKnown);
    return { start, holds: await holdsIn(start) };
  };

  return { snapshotOutputs, commitOutputs, holdOutputs, takeHeldBack, withKnownHolds };
}
