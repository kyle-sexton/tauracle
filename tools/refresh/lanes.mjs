import { existsSync } from "node:fs";

import { untrustedEnv } from "../refresh-claude.mjs";
import { outputLines } from "../refresh-main.mjs";

export function freeName(base, taken) {
  let name = base;
  for (let n = 2; taken(name); n += 1) name = `${base}-${n}`;
  return name;
}

const worktreesIn = (text) =>
  text
    .split(/\r?\n\r?\n/)
    .map((stanza) =>
      Object.fromEntries(
        stanza
          .split(/\r?\n/)
          .filter(Boolean)
          .map((line) => /^(\S+) ?(.*)$/.exec(line).slice(1)),
      ),
    )
    .filter((w) => w.worktree);

const refOf = (branch) => `refs/heads/${branch}`;
const isAt = (w, path) => w.worktree.toLowerCase() === path.toLowerCase();

function whyNotMine(listed, { branch, worktree, base }) {
  const ref = refOf(branch);
  if (!listed) return "git lists no worktrees";
  const there = listed.filter((w) => isAt(w, worktree));
  const isMine = (w) => w.branch === ref || (w.branch === undefined && w.HEAD === base);
  if (!there.length && existsSync(worktree)) return "git does not list that worktree";
  if (!there.every(isMine)) return "that worktree is registered for something else";
  return listed.some((w) => w.branch === ref && !isAt(w, worktree))
    ? "another worktree has that branch"
    : null;
}

export function refreshLanes({ git: gitHere, commitOf, laneRoot, day, log, failTail }) {
  // Invariant: making or removing a worktree runs hooks and settings a repair may have changed.
  const git = (args) => gitHere(args, untrustedEnv());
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
    const deleted = await git(["update-ref", "-d", refOf(branch), sha]);
    log("cleanup", `update-ref -d ${branch} at ${sha.slice(0, 7)} exit=${deleted.code}`);
    if (deleted.code) failTail(deleted);
    return !deleted.code;
  };

  const removeLane = async (lane, sha, options) => {
    await dropWorktree(lane, options);
    return dropBranch(lane.branch, sha);
  };

  const worktrees = async () => {
    const r = await git(["worktree", "list", "--porcelain"]);
    return r.code ? null : worktreesIn(r.stdout);
  };

  const removeHalfMade = async (lane) => {
    if (!(await dropWorktree(lane, { force: true }))) return "its worktree is not removed";
    const left = await worktrees();
    const isGone = left && !left.some((w) => isAt(w, lane.worktree));
    return isGone ? null : "that worktree is not seen removed";
  };

  const undoHalfMade = async (lane) => {
    const { branch, worktree, base } = lane;
    const listed = await worktrees();
    const isThere = listed?.some((w) => isAt(w, worktree));
    const why = whyNotMine(listed, lane) ?? (isThere ? await removeHalfMade(lane) : null);
    if (why) log("cleanup", `failed: ${branch} and ${worktree} stay: ${why}`);
    else if (await commitOf(refOf(branch))) await dropBranch(branch, base);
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
