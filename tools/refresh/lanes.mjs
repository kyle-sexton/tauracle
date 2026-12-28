import { existsSync } from "node:fs";

import { outputLines } from "../refresh-main.mjs";

export function freeName(base, taken) {
  let name = base;
  for (let n = 2; taken(name); n += 1) name = `${base}-${n}`;
  return name;
}

export function refreshLanes({ git, commitOf, laneRoot, day, log, failTail }) {
  const stillInWorktree = new Set();

  const dropWorktree = async ({ branch, worktree }, { force = false } = {}) => {
    const target = [...(force ? ["--force"] : []), worktree];
    const removed = await git(["worktree", "remove", ...target]);
    log("cleanup", `worktree remove ${target.join(" ")} exit=${removed.code}`);
    if (!removed.code) return true;
    failTail(removed);
    stillInWorktree.add(branch);
    return false;
  };

  const dropBranch = async (branch, sha) => {
    if (stillInWorktree.has(branch) || !sha) {
      const why = sha ? "its worktree is not removed" : "the commit it should be at is not known";
      log("cleanup", `failed: ${branch} stays: ${why}`);
      return false;
    }
    const deleted = await git(["update-ref", "-d", `refs/heads/${branch}`, sha]);
    log("cleanup", `update-ref -d ${branch} at ${sha.slice(0, 7)} exit=${deleted.code}`);
    if (deleted.code) failTail(deleted);
    return !deleted.code;
  };

  const removeLane = async (lane, sha, options) => {
    await dropWorktree(lane, options);
    return dropBranch(lane.branch, sha);
  };

  const undoHalfMade = async (lane) => {
    const { branch, worktree } = lane;
    const listed = await git(["worktree", "list", "--porcelain"]);
    const mine = `worktree ${worktree}`.toLowerCase();
    const known = outputLines(listed).some((l) => l.toLowerCase() === mine);
    if (listed.code || (!known && existsSync(worktree))) {
      log("cleanup", `failed: ${branch} and ${worktree} stay: git does not list that worktree`);
      return;
    }
    if (known && !(await dropWorktree(lane, { force: true }))) return;
    if (await commitOf(`refs/heads/${branch}`)) await dropBranch(branch, lane.base);
  };

  const openLane = async (suffix, from) => {
    const wanted = `${day()}${suffix}`;
    const listed = await git([
      "branch",
      "--list",
      "--format=%(refname:short)",
      `refresh/${day()}*`,
    ]);
    if (listed.code) {
      failTail(listed);
      return { branch: `refresh/${wanted}`, code: listed.code };
    }
    const taken = outputLines(listed);
    const name = freeName(
      wanted,
      (n) => taken.includes(`refresh/${n}`) || existsSync(`${laneRoot}${n}`),
    );
    const lane = {
      branch: `refresh/${name}`,
      worktree: `${laneRoot}${name}`,
      base: await commitOf(from),
    };
    const added = await git(["worktree", "add", "-b", lane.branch, lane.worktree, from]);
    if (added.code) {
      failTail(added);
      await undoHalfMade(lane);
    }
    return { ...lane, code: added.code };
  };

  return { openLane, dropWorktree, dropBranch, removeLane };
}
