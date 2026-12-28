import { resolve } from "node:path";

import { changeLockedIndex, refusal } from "./index-lock.mjs";
import { filesToMove } from "./moved-files.mjs";

const NO_FILE_MOVED = { restore: async () => true };

export function branchMover({
  repo,
  workBranch,
  git,
  commitOf,
  headBranch,
  whyMoved,
  offWork,
  noteMoving,
  halt,
  failTail,
}) {
  const WORK_REF = `refs/heads/${workBranch}`;
  const moveRef = (to, from) => git(["update-ref", WORK_REF, to, from]);
  // Invariant: with two trees git keeps each local change the move does not touch, else refuses.
  const moveFiles = (from, to, env, ...flags) =>
    git(["read-tree", "-m", "-u", ...flags, from, to], env);

  const whyNotAt = async (commit) =>
    (await whyMoved(commit)) ??
    ((await commitOf("MERGE_HEAD")) ? "a merge here is not finished" : null);

  const prepare = async (from, to, env) => {
    const why = await whyNotAt(from);
    if (why) return { refused: refusal(why) };
    await git(["update-index", "-q", "--refresh"], env);
    const possible = await moveFiles(from, to, env, "-n");
    if (possible.code) return { refused: possible };
    return { files: await filesToMove({ repo, git, from, to, env }) };
  };

  return async function moveBranch(from, to) {
    const done = { isNoted: false, mayHaveMoved: false, files: NO_FILE_MOVED };
    let isLeft = false;

    const change = async (env) => {
      const { refused, files } = await prepare(from, to, env);
      if (refused) return refused;
      // Invariant: the ledger says a move is under way before anything moves, else a run killed
      // during it leaves files of one commit under the other with nothing to tell the next run.
      await noteMoving({ from, to });
      done.isNoted = true;
      done.mayHaveMoved = true;
      const ref = await moveRef(to, from);
      if (ref.code) {
        // Invariant: a command that failed may still have moved the branch; only the branch tells.
        done.mayHaveMoved = (await commitOf(WORK_REF)) !== from;
        return ref;
      }
      const on = await headBranch();
      if (on !== workBranch) return refusal(offWork(on));
      done.files = files;
      const moved = await moveFiles(from, to, env);
      if (moved.code || (await files.areMoved())) return moved;
      return refusal(`not every file here is the one of ${to.slice(0, 7)}`);
    };
    const undo = async () => {
      if (!done.mayHaveMoved) return;
      isLeft = true;
      const ref = await moveRef(from, to);
      if (ref.code) failTail(ref);
      const areBack = await done.files.restore();
      isLeft = Boolean(ref.code) || !areBack;
    };

    let moved;
    try {
      const index = await git(["rev-parse", "--git-path", "index"]);
      moved = index.code
        ? index
        : await changeLockedIndex(resolve(repo, index.stdout.trim()), change, undo);
    } catch (error) {
      moved = refusal(error.message);
    }
    if (isLeft)
      halt(
        `The main checkout may have moved only in part from ${from.slice(0, 7)} to ${to.slice(0, 7)}, and could not be moved back; nothing more is built, merged or published. Compare \`git log -3 ${workBranch}\` and \`git status\` there with those two commits.`,
      );
    else if (done.isNoted) await noteMoving(undefined);
    return { ...moved, left: isLeft };
  };
}
