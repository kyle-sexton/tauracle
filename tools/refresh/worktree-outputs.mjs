import { lstatSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS, remove } from "./files.mjs";

const UNMERGED = /^(?:U.|.U|AA|DD)$/;
const STAGED_WHOLE = /^[^?!] $/;

export async function commitPaths(gitIn, cwd, paths, messages) {
  const added = await gitIn(cwd, ["add", "--", ...paths]);
  return added.code
    ? added
    : gitIn(cwd, ["commit", ...messages.flatMap((m) => ["-m", m]), "--", ...paths]);
}

function plainFile(root, path) {
  const at = join(root, path);
  const found = lstatSync(at, { throwIfNoEntry: false });
  if (!found) return null;
  if (!found.isFile()) throw new Error(`${path} is no plain file`);
  return readFileSync(at);
}

const sameBytes = (a, b) => (a && b ? a.equals(b) : a === b);
const sameFiles = (a, b) =>
  a.size === b.size && [...a].every(([path, bytes]) => sameBytes(bytes, b.get(path)));

function copyFiles(files, to) {
  for (const [path, bytes] of files) {
    const target = join(to, path);
    remove(target);
    if (!bytes) continue;
    mkdirSync(dirname(target), { recursive: true });
    retryBusy(() => writeFileSync(target, bytes), BUSY_MS);
  }
}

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
  const namesOf = (paths) => paths.join(" and ");

  const refuse = (step, why, r) => {
    log(step, `failed: ${why}`);
    if (r) failTail(r);
    fail(step);
  };

  const changesIn = async (cwd, paths, ...flags) => {
    const r = await gitIn(cwd, [
      "status",
      "--porcelain",
      "-z",
      "--untracked-files=all",
      "--no-renames",
      ...flags,
      "--",
      ...paths,
    ]);
    if (r.code) throw new Error(`git status exit=${r.code} ${r.stderr}`.trim());
    return r.stdout
      .split("\0")
      .filter(Boolean)
      .map((entry) => ({ state: entry.slice(0, 2), path: entry.slice(3) }));
  };

  const changedFiles = async (paths) => {
    const changes = await changesIn(repo, paths);
    const unmerged = changes.find((c) => UNMERGED.test(c.state));
    if (unmerged) throw new Error(`${unmerged.path} is not merged`);
    return new Map(changes.map(({ path }) => [path, plainFile(repo, path)]));
  };

  const changedSince = async (start, paths) => {
    const on = await headBranch();
    if (on !== workBranch) return offWork(on);
    if ((await commitOf("HEAD")) !== start.head) return `${workBranch} here has another commit now`;
    try {
      const same = sameFiles(start.files, await changedFiles(paths));
      return same ? null : `${namesOf(paths)} changed here meanwhile`;
    } catch (error) {
      return error.message;
    }
  };

  const holdsAll = async ({ worktree }, paths, files) => {
    const changes = await changesIn(worktree, paths, "--ignored");
    return (
      changes.every((c) => STAGED_WHOLE.test(c.state)) &&
      [...files].every(([path, bytes]) => sameBytes(bytes, plainFile(worktree, path)))
    );
  };

  const carry = async (step, suffix, paths) => {
    const left = `${namesOf(paths)} stays uncommitted`;
    const start = { head: await commitOf("HEAD") };
    try {
      start.files = await changedFiles(paths);
    } catch (error) {
      refuse(step, `${error.message}; ${left}`);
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
      if (await holdsAll(lane, paths, start.files)) return { start, lane, commit, tip, discard };
      await discard(`${lane.branch} does not hold ${namesOf(paths)} as here`, commit);
    } catch (error) {
      await discard(`${lane.branch} has no whole copy: ${error.message}`);
    }
    return null;
  };

  const stageAs = async (tree, paths) => {
    const staged = await git(["restore", `--source=${tree}`, "--staged", "--", ...paths]);
    if (!staged.code) await git(["update-index", "-q", "--refresh"]);
    return staged;
  };
  const staged = async (tree, paths, move) => {
    const set = await stageAs(tree, paths);
    if (set.code) return set;
    const moved = await git(move);
    if (moved.code) {
      const back = await stageAs("HEAD", paths);
      if (back.code) failTail(back);
    }
    return moved;
  };

  const keepBranch = async (lane) => {
    heldBranches.push(lane.branch);
    await dropWorktree(lane);
  };

  const commitOutputs = async (paths) => {
    const names = namesOf(paths);
    const head = await headBranch();
    if (head !== workBranch) {
      log("consensus", `waits: ${offWork(head)}; ${names} stays uncommitted`);
      return false;
    }
    const carried = await carry("consensus", "-outputs", paths);
    if (!carried) return false;
    const { start, lane, commit, tip, discard } = carried;
    if (commit.code) {
      await discard(`commit exit=${commit.code}`, commit);
      return false;
    }
    const why = await changedSince(start, paths);
    if (why) {
      refuse("consensus", `${why}; it stays as it is, and what was tested is on ${lane.branch}`);
      await keepBranch(lane);
      return false;
    }
    const moved = await staged(tip, paths, ["merge", "--ff-only", tip]);
    if (moved.code || (await commitOf(`refs/heads/${workBranch}`)) !== tip) {
      refuse(
        "consensus",
        `${workBranch} does not take ${lane.branch} in (exit=${moved.code}); ${names} stays as it is here`,
        moved,
      );
      await keepBranch(lane);
      return false;
    }
    await removeLane(lane, tip);
    log("consensus", `committed ${names} on ${workBranch}`);
    return true;
  };

  const holdOutputs = async (paths) => {
    const names = namesOf(paths);
    const head = await headBranch();
    if (head !== workBranch) {
      log("hold", `skipped: ${offWork(head)}; ${names} stays uncommitted`);
      return null;
    }
    const carried = await carry("hold", "-data", paths);
    if (!carried) return null;
    const { start, lane, commit, tip } = carried;
    if (commit.code)
      refuse(
        "hold",
        `${names} not committed on ${lane.branch} (exit=${commit.code}); the change stays in ${lane.worktree}`,
        commit,
      );
    const tree = tip || (await gitIn(lane.worktree, ["write-tree"])).stdout.trim();
    const why = await changedSince(start, paths);
    const cleared = why
      ? { code: 1, stdout: "", stderr: why }
      : await staged(tree, paths, ["read-tree", "-m", "-u", tree, start.head]);
    if (cleared.code)
      refuse("hold", `${names} stays changed in this checkout (exit=${cleared.code})`, cleared);
    if (commit.code) return null;
    await keepBranch(lane);
    if (cleared.code) return null;
    log(
      "hold",
      `${names} committed on ${lane.branch}; ${workBranch} keeps its last tested outputs`,
    );
    return lane.branch;
  };

  const takeHeldBack = async (branch, paths) =>
    (await changesIn(repo, paths)).length
      ? {
          code: 1,
          stdout: "",
          stderr: `${namesOf(paths)} changed here meanwhile`,
        }
      : git(["restore", `--source=${branch}`, "--worktree", "--", ...paths]);

  const withKnownHolds = async (paths, { added, removed, broke }) => {
    if (broke) return paths;
    const all = [...new Set([...paths, knownDir])];
    if (added.length || removed.length) return all;
    const status = await git(["status", "--porcelain", "--", knownDir]);
    if (status.code) refuse("audit", `git status exit=${status.code}`, status);
    const left = status.stdout.includes(knownDir) && (await headBranch()) === workBranch;
    return left ? all : paths;
  };

  return { commitOutputs, holdOutputs, takeHeldBack, withKnownHolds };
}
