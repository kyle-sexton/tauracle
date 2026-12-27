import { cpSync, existsSync, mkdirSync, rmSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";

const BUSY_MS = 5000;

export async function commitPaths(gitIn, cwd, paths, messages) {
  const added = await gitIn(cwd, ["add", "--", ...paths]);
  return added.code
    ? added
    : gitIn(cwd, ["commit", ...messages.flatMap((m) => ["-m", m]), "--", ...paths]);
}

function mirrorPaths(from, to, paths) {
  for (const p of paths) {
    const [source, target] = [join(from, p), join(to, p)];
    rmSync(target, {
      recursive: true,
      force: true,
      maxRetries: 10,
      retryDelay: 100,
    });
    if (!existsSync(source)) continue;
    mkdirSync(dirname(target), { recursive: true });
    retryBusy(() => cpSync(source, target, { recursive: true }), BUSY_MS);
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
  openLane,
  dropWorktree,
  dropBranch,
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
  const restoreHead = (paths) =>
    git(["restore", "--source=HEAD", "--staged", "--worktree", "--", ...paths]);
  const takeOut = async (paths) => {
    const added = await git(["add", "--", ...paths]);
    return added.code ? added : restoreHead(paths);
  };
  const putBack = (branch, paths) =>
    git(["restore", `--source=${branch}`, "--worktree", "--", ...paths]);

  const commitInLane = async (lane, paths) => {
    try {
      mirrorPaths(repo, lane.worktree, paths);
    } catch (error) {
      return { code: 1, stdout: "", stderr: error.message };
    }
    return commitPaths(gitIn, lane.worktree, paths, [outputsMessage(paths, day())]);
  };
  const discard = async ({ branch, worktree }) => {
    const removed = await git(["worktree", "remove", "--force", worktree]);
    log("cleanup", `worktree remove --force ${worktree} exit=${removed.code}`);
    const deleted = await git(["update-ref", "-d", `refs/heads/${branch}`]);
    if (removed.code || deleted.code) failTail(removed.code ? removed : deleted);
  };

  const refuse = (step, why, r) => {
    log(step, `failed: ${why}`);
    if (r) failTail(r);
    fail(step);
  };

  const land = async (lane, paths) => {
    const cleared = await takeOut(paths);
    const moved = cleared.code ? cleared : await git(["merge", "--ff-only", lane.branch]);
    if (!moved.code) return true;
    const back = await putBack(lane.branch, paths);
    refuse(
      "consensus",
      `${workBranch} does not take ${lane.branch} in (exit=${moved.code}); ${paths.join(" and ")} ${back.code ? `stays on ${lane.branch}` : "stays uncommitted"}`,
      moved,
    );
    if (back.code) {
      failTail(back);
      heldBranches.push(lane.branch);
      await dropWorktree(lane.worktree);
    } else await discard(lane);
    return false;
  };

  const commitOutputs = async (paths) => {
    const names = paths.join(" and ");
    const head = await headBranch();
    if (head !== workBranch) {
      log("consensus", `waits: ${offWork(head)}; ${names} stays uncommitted`);
      return false;
    }
    const lane = await openLane("-outputs", workBranch);
    if (lane.code) {
      refuse("consensus", `no worktree (exit=${lane.code}); ${names} stays uncommitted`);
      return false;
    }
    const committed = await commitInLane(lane, paths);
    if (committed.code) {
      refuse("consensus", `commit exit=${committed.code}; ${names} stays uncommitted`, committed);
      await discard(lane);
      return false;
    }
    if (!(await land(lane, paths))) return false;
    await dropWorktree(lane.worktree);
    await dropBranch(lane.branch);
    log("consensus", `committed ${names} on ${workBranch}`);
    return true;
  };

  const leaveUncommitted = async (paths) => {
    if (paths.includes(knownDir)) await restoreHead([knownDir]);
    return `${paths.filter((p) => p !== knownDir).join(" and ") || "nothing"} stays uncommitted`;
  };

  const holdOutputs = async (paths) => {
    const names = paths.join(" and ");
    const head = await headBranch();
    if (head !== workBranch) {
      const left = await leaveUncommitted(paths);
      log("hold", `skipped: ${offWork(head)}; ${left}`);
      return null;
    }
    const lane = await openLane("-data", workBranch);
    if (lane.code) {
      const left = await leaveUncommitted(paths);
      refuse("hold", `${lane.branch} has no worktree (exit=${lane.code}); ${left}`);
      return null;
    }
    const committed = await commitInLane(lane, paths);
    const cleared = await takeOut(paths);
    if (cleared.code)
      refuse("hold", `${names} is still changed in this checkout (exit=${cleared.code})`, cleared);
    if (committed.code) {
      refuse(
        "hold",
        `${names} not committed on ${lane.branch} (exit=${committed.code}); the change stays in ${lane.worktree}`,
        committed,
      );
      return null;
    }
    await dropWorktree(lane.worktree);
    heldBranches.push(lane.branch);
    log(
      "hold",
      `${names} committed on ${lane.branch}; ${workBranch} keeps its last tested outputs`,
    );
    return lane.branch;
  };

  return { commitOutputs, holdOutputs };
}
