import { existsSync, rmSync, statSync } from "node:fs";
import { basename, join } from "node:path";

import { untrustedEnv } from "../refresh-claude.mjs";
import { isMovedInPart } from "./moved-files.mjs";
import { commitUnfinished } from "./repair-lane.mjs";

const LOCK_LEFT_MS = 60 * 60000;
const LANE_NAME = /^\d{4}-\d\d-\d\d(-\w+)*$/;

export function cutOffWork({
  repo,
  workBranch,
  upstream,
  laneRoot,
  git,
  gitIn,
  commitOf,
  headBranch,
  headCommit,
  isIn,
  now,
  ledger,
  updateLedger,
  dropWorktree,
  backTo,
  haltStillIn,
  isStuck,
  gameRunning,
  gameWait,
  log,
  fail,
  failTail,
  halt,
  noteOnce,
}) {
  const step = "recover";
  const short = (commit) => commit.slice(0, 7);

  const dropOldLock = () => {
    const gitLock = join(repo, ".git", "index.lock");
    if (!existsSync(gitLock) || now().getTime() - statSync(gitLock).mtimeMs <= LOCK_LEFT_MS) return;
    rmSync(gitLock, { force: true });
    log(step, "removed a .git/index.lock over an hour old");
  };

  const checkMove = async () => {
    const { moving } = ledger();
    if (!moving) return;
    const { from, to } = moving;
    if (await isMovedInPart({ repo, git, from, to })) {
      halt(
        `The main checkout still has files of a move of ${workBranch} from ${short(from)} to ${short(to)} that was not finished; look at \`git status\` there and restore or commit them.`,
      );
      return;
    }
    await updateLedger({ moving: undefined });
    log(step, `the move from ${short(from)} to ${short(to)} left no file behind`);
  };

  const takeMergeBack = async () => {
    const { merging } = ledger();
    if (!merging) return;
    if ((await commitOf("MERGE_HEAD")) === merging) {
      const abort = await git(["merge", "--abort"]);
      log(step, `a merge of ${short(merging)} was cut off; merge --abort exit=${abort.code}`);
      if (abort.code) {
        failTail(abort);
        halt(
          "A merge in the main checkout was cut off and cannot be taken back: `git merge --abort` there.",
        );
        return;
      }
    }
    await updateLedger({ merging: undefined });
  };

  const isAccepted = async ({ at }) =>
    (await isIn(at, upstream)) ||
    (await commitOf(`${upstream}^{tree}`)) === (await commitOf(`${at}^{tree}`));
  const settleRefused = async () => {
    const { refused } = ledger();
    if (!refused) return;
    await git(["fetch", "origin", workBranch]);
    if (await isAccepted(refused))
      log(step, `the refused merge ${short(refused.at)} is on origin now, so it is accepted`);
    else if ((await headBranch()) === workBranch && (await headCommit()) === refused.at)
      log(step, `a refused merge is still in; ${(await backTo(refused)).said}`);
    else if (await isIn(refused.at, workBranch)) await haltStillIn(refused);
    if (!isStuck()) await updateLedger({ refused: undefined });
  };

  const switchBack = async () => {
    const head = await headBranch();
    if (!head.startsWith("refresh/")) return;
    if (gameRunning()) {
      log(
        step,
        `waits: this checkout was left on ${head}; ${gameWait}, so a run with the game closed switches back to ${workBranch}`,
      );
      fail(step);
      return;
    }
    const back = await git(["switch", workBranch]);
    log(step, `this checkout was left on ${head}; switch ${workBranch} exit=${back.code}`);
    if (!back.code) return;
    failTail(back);
    fail(step);
  };

  const keepUnfinished = async (path) => {
    const { failed, why } = await commitUnfinished({
      gitIn,
      worktree: path,
      workBranch,
    });
    if (!why) return true;
    if (failed) failTail(failed);
    log(step, `failed: ${path} stays uncommitted: ${why}`);
    fail(step);
    noteOnce(
      `The worktree \`${basename(path)}\` beside the main checkout has unfinished work the run does not commit: ${why}; look at it, then \`git worktree remove --force\` it.`,
    );
    return false;
  };

  const isLeftLane = (path) =>
    path !== ledger().pendingMerge?.worktree &&
    path.toLowerCase().startsWith(laneRoot.toLowerCase()) &&
    LANE_NAME.test(path.slice(laneRoot.length));
  const clearLanes = async () => {
    await git(["worktree", "prune"], untrustedEnv());
    const { stdout } = await git(["worktree", "list", "--porcelain"], untrustedEnv());
    const paths = [...stdout.matchAll(/^worktree (.+)$/gm)].map(([, path]) => path);
    for (const path of paths.filter(isLeftLane)) {
      log(step, `${path} is left from an earlier run`);
      if (await keepUnfinished(path)) await dropWorktree({ worktree: path });
    }
  };

  return async function recover() {
    try {
      dropOldLock();
      for (const settle of [checkMove, takeMergeBack, settleRefused, switchBack, clearLanes]) {
        await settle();
        if (isStuck()) return;
      }
    } catch (error) {
      halt(
        "What an earlier run may have left in the main checkout could not be looked at or settled, so nothing is built, merged or published; the `recover` step of the log says why.",
      );
      throw error;
    }
  };
}
