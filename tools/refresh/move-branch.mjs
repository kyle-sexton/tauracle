import { resolve } from "node:path";

import { changeLockedIndex, refusal } from "./index-lock.mjs";

export function branchMover({
  repo,
  workBranch,
  gitIn,
  commitOf,
  headCommit,
  headBranch,
  offWork,
  halt,
  failTail,
}) {
  const git = (args, env) => gitIn(repo, args, env);
  const moveRef = (to, from) => git(["update-ref", `refs/heads/${workBranch}`, to, from]);
  // Invariant: with two trees git keeps each local change the move does not touch, else refuses.
  const moveFiles = (from, to, env, ...flags) =>
    git(["read-tree", "-m", "-u", ...flags, from, to], env);

  const whyNotAt = async (commit) => {
    const on = await headBranch();
    if (on !== workBranch) return offWork(on);
    if ((await headCommit()) !== commit) return `${workBranch} here has another commit now`;
    return (await commitOf("MERGE_HEAD")) ? "a merge here is not finished" : null;
  };

  return async function moveBranch(from, to) {
    const done = { ref: false, files: false };
    let isLeft = false;

    const change = async (env) => {
      const why = await whyNotAt(from);
      if (why) return refusal(why);
      await git(["update-index", "-q", "--refresh"], env);
      const possible = await moveFiles(from, to, env, "-n");
      if (possible.code) return possible;
      const ref = await moveRef(to, from);
      if (ref.code) return ref;
      done.ref = true;
      const on = await headBranch();
      if (on !== workBranch) return refusal(offWork(on));
      const files = await moveFiles(from, to, env);
      done.files = !files.code;
      return files;
    };
    const undo = async (env) => {
      if (!done.ref) return;
      isLeft = true;
      const ref = await moveRef(from, to);
      const back = ref.code || !done.files ? ref : await moveFiles(to, from, env);
      isLeft = Boolean(back.code);
      if (isLeft) failTail(back);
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
        `The main checkout moved only in part from ${from.slice(0, 7)} to ${to.slice(0, 7)}, and could not be moved back; nothing more is built, merged or published. Compare \`git log -3 ${workBranch}\` and \`git status\` there with those two commits.`,
      );
    return { ...moved, left: isLeft };
  };
}
