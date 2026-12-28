import { basename, resolve } from "node:path";

import { changeLockedIndex, refusal } from "./index-lock.mjs";
import { holdsSinceHead } from "./known-holds.mjs";
import { hasPlainFile, readPlainFile, removePlainFile, writePlainFile } from "./plain-files.mjs";

const UNMERGED = /^(?:U.|.U|AA|DD)$/;
const STAGED_WHOLE = /^[^?!] $/;
const STAGED_DELETION = /^D/;
const NO_HOLDS = { added: [], removed: [] };

export async function commitPaths(gitIn, cwd, paths, messages) {
  const added = await gitIn(cwd, ["add", "--", ...paths]);
  return added.code
    ? added
    : gitIn(cwd, ["commit", ...messages.flatMap((m) => ["-m", m]), "--", ...paths]);
}

const sameBytes = (a, b) => (a && b ? a.equals(b) : a === b);
const sameContents = (a, b) =>
  a.index === b.index &&
  a.files.size === b.files.size &&
  [...a.files].every(([path, bytes]) => sameBytes(bytes, b.files.get(path)));

function copyFiles(files, to) {
  for (const [path, bytes] of files)
    if (bytes) writePlainFile(to, path, bytes);
    else removePlainFile(to, path);
}

const listed = (r) => r.stdout.split("\0").filter(Boolean);
const literally = (paths) => paths.map((path) => `:(literal)${path}`);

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
  heldBranches,
  knownDir,
}) {
  const git = (args) => gitIn(repo, args);
  const WORK_REF = `refs/heads/${workBranch}`;
  const namesOf = (paths) => paths.join(" and ");

  const refuse = (step, why, r) => {
    log(step, `failed: ${why}`);
    if (r) failTail(r);
    fail(step);
  };
  const gitOrThrow = async (cwd, args) => {
    const r = await gitIn(cwd, args);
    if (r.code) throw new Error(`git ${args[0]} exit=${r.code} ${r.stderr}`.trim());
    return r;
  };

  const changesIn = async (cwd, paths, ...flags) => {
    const status = ["status", "--porcelain", "-z", "--untracked-files=all", "--no-renames"];
    return listed(await gitOrThrow(cwd, [...status, ...flags, "--", ...paths])).map((entry) => ({
      state: entry.slice(0, 2),
      path: entry.slice(3),
    }));
  };

  const contentsOf = async (paths) => {
    const changes = await changesIn(repo, paths);
    const unmerged = changes.find((c) => UNMERGED.test(c.state));
    if (unmerged) throw new Error(`${unmerged.path} is not merged`);
    const replaced = changes.find(
      (c) => STAGED_DELETION.test(c.state) && hasPlainFile(repo, c.path),
    );
    if (replaced)
      throw new Error(`${replaced.path} is staged as deleted, yet a file is in its place`);
    const files = new Map(changes.map(({ path }) => [path, readPlainFile(repo, path)]));
    const { stdout: index } = await gitOrThrow(repo, ["ls-files", "--stage", "-z", "--", ...paths]);
    return { files, index };
  };

  const snapshot = async (paths) => {
    const start = { branch: await headBranch(), head: await commitOf("HEAD") };
    if (!paths.length) return start;
    try {
      return { ...start, ...(await contentsOf(paths)) };
    } catch (error) {
      return { ...start, why: error.message };
    }
  };

  const changedSince = async (start, paths) => {
    if (start.why) return start.why;
    const on = await headBranch();
    if (on !== workBranch) return offWork(on);
    if ((await commitOf("HEAD")) !== start.head) return `${workBranch} here has another commit now`;
    try {
      const same = sameContents(start, await contentsOf(paths));
      return same ? null : `${namesOf(paths)} changed here meanwhile`;
    } catch (error) {
      return error.message;
    }
  };

  const holdsAll = async ({ worktree }, paths, { files }) => {
    const changes = await changesIn(worktree, paths, "--ignored");
    return (
      changes.every((c) => STAGED_WHOLE.test(c.state)) &&
      [...files].every(([path, bytes]) => sameBytes(bytes, readPlainFile(worktree, path)))
    );
  };
  const holdsMore = async (tip, paths, { head }) => {
    const others = paths.map((path) => `:(exclude)${path}`);
    return (await git(["diff", "--quiet", head, tip, "--", ".", ...others])).code !== 0;
  };

  const carry = async (step, suffix, paths, start) => {
    const left = `${namesOf(paths)} stays uncommitted`;
    const changed = await changedSince(start, paths);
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
      const commit = await commitPaths(gitIn, lane.worktree, paths, [outputsMessage(paths, day())]);
      if (!commit.code) tip = await commitOf(`refs/heads/${lane.branch}`);
      const whole = await holdsAll(lane, paths, start);
      if (whole && !(tip && (await holdsMore(tip, paths, start))))
        return { lane, commit, tip, discard };
      await discard(
        `${lane.branch} ${whole ? "changes more than" : "does not hold"} ${namesOf(paths)} as here`,
        commit,
      );
    } catch (error) {
      await discard(`${lane.branch} has no whole copy: ${error.message}`);
    }
    return null;
  };

  const changeIndex = async (start, paths, tree, change) => {
    const index = await git(["rev-parse", "--git-path", "index"]);
    if (index.code) return index;
    return changeLockedIndex(resolve(repo, index.stdout.trim()), async (env) => {
      const why = await changedSince(start, paths);
      if (why) return refusal(why);
      const locked = (args) => gitIn(repo, args, env);
      const set = await locked(["restore", `--source=${tree}`, "--staged", "--", ...paths]);
      if (set.code) return set;
      await locked(["update-index", "-q", "--refresh"]);
      return change(locked);
    });
  };
  const land = async (start, paths, tip) => {
    let moved = false;
    const landed = await changeIndex(start, paths, tip, async () => {
      const r = await git(["update-ref", WORK_REF, tip, start.head]);
      moved = !r.code;
      if (!moved) return r;
      const on = await headBranch();
      return on === workBranch ? r : refusal(offWork(on));
    });
    if (landed.code && moved) {
      const back = await git(["update-ref", WORK_REF, start.head, tip]);
      if (back.code) failTail(back);
    }
    return landed;
  };

  const keepBranch = async (lane) => {
    heldBranches.push(lane.branch);
    await dropWorktree(lane);
  };

  const commitOutputs = async (paths, start) => {
    const names = namesOf(paths);
    if (start.branch !== workBranch) {
      log("consensus", `waits: ${offWork(start.branch)}; ${names} stays uncommitted`);
      return null;
    }
    const carried = await carry("consensus", "-outputs", paths, start);
    if (!carried) return null;
    const { lane, commit, tip, discard } = carried;
    if (commit.code) {
      await discard(`commit exit=${commit.code}`, commit);
      return null;
    }
    const landed = await land(start, paths, tip);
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

  const filesBetween = async (base, tip, ...only) =>
    listed(
      await gitOrThrow(repo, [
        ...["diff", "--name-only", "-z", "--no-renames", base, tip],
        ...["--", ...literally(only)],
      ]),
    );

  const holdOutputs = async (paths) => {
    const names = namesOf(paths);
    const start = await snapshot(paths);
    if (start.branch !== workBranch) {
      log("hold", `skipped: ${offWork(start.branch)}; ${names} stays uncommitted`);
      return null;
    }
    const carried = await carry("hold", "-data", paths, start);
    if (!carried) return null;
    const { lane, commit, tip } = carried;
    if (commit.code)
      refuse(
        "hold",
        `${names} not committed on ${lane.branch} (exit=${commit.code}); the change stays in ${lane.worktree}`,
        commit,
      );
    const files = tip ? await filesBetween(start.head, tip) : [];
    const tree = tip || (await gitIn(lane.worktree, ["write-tree"])).stdout.trim();
    const cleared = await changeIndex(start, paths, tree, (locked) =>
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
    return { branch: lane.branch, sha: tip, baseSha: start.head, files };
  };

  const takeHeldBack = async ({ sha, baseSha, files }, paths) => {
    const on = await headBranch();
    if (on !== workBranch) return refusal(offWork(on));
    const changed = [
      ...(await changesIn(repo, paths)),
      ...(await changesIn(repo, literally(files), "--ignored")),
    ];
    if (changed.length) return refusal(`${changed[0].path} changed here meanwhile`);
    if ((await git(["merge-base", "--is-ancestor", baseSha, "HEAD"])).code)
      return refusal(`${workBranch} here no longer holds ${baseSha.slice(0, 7)}`);
    const both = await filesBetween(baseSha, "HEAD", ...files);
    if (both.length) return refusal(`${namesOf(both)} changed on ${workBranch} too`);
    return git(["restore", `--source=${sha}`, "--worktree", "--", ...literally(files)]);
  };

  const knownListsChanged = async () => {
    const status = await git(["status", "--porcelain", "--", knownDir]);
    if (status.code) refuse("audit", `git status exit=${status.code}`, status);
    return status.stdout.includes(knownDir);
  };

  const holdsHere = async (audited) => {
    try {
      return await holdsSinceHead({
        changes: await changesIn(repo, [knownDir]),
        fileInHead: async (path) => (await gitOrThrow(repo, ["show", `HEAD:${path}`])).stdout,
        fileHere: (path) => readPlainFile(repo, path),
      });
    } catch (error) {
      return { ...audited, unread: `the known lists are not compared: ${error.message}` };
    }
  };

  const withKnownHolds = async (paths, audit) => {
    const stranded = audit ? await knownListsChanged() : false;
    const audited = audit ? await audit() : NO_HOLDS;
    if (audited.broke) return { all: paths, holds: audited };
    const all = [...new Set([...paths, knownDir])];
    const changed = await knownListsChanged();
    if (changed && (await headBranch()) === workBranch)
      return { all, holds: await holdsHere(audited) };
    const holds = stranded && !changed ? NO_HOLDS : audited;
    return { all: holds.added.length || holds.removed.length ? all : paths, holds };
  };

  return { snapshot, commitOutputs, holdOutputs, takeHeldBack, withKnownHolds };
}
