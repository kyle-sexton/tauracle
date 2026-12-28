import { outputLines } from "../refresh-main.mjs";

export function branchMerger({
  git,
  commitOf,
  isIn,
  whyMoved,
  workBranch,
  noteMerging,
  log,
  halt,
  failTail,
}) {
  const WORK_REF = `refs/heads/${workBranch}`;

  // Invariant: git notes the commit it fast-forwards from in ORIG_HEAD; another one there, or a
  // branch without the tip, means the step was not the one from `before` to `tip`.
  const fastForwarded = async (tip, before) => {
    const now = await commitOf(WORK_REF);
    const how = "fast-forward";
    if (now === before) return (await isIn(tip, before)) ? { how, before, merged: before } : null;
    const isTheStep =
      (await commitOf("ORIG_HEAD")) === before &&
      (await isIn(before, tip)) &&
      (await isIn(tip, WORK_REF));
    return isTheStep ? { how, before, merged: tip } : null;
  };

  const mergeMade = async (tip, since) => {
    const commits = await git(["rev-list", "--parents", `${since}..${WORK_REF}`]);
    if (commits.code) return null;
    const made = outputLines(commits)
      .map((line) => line.split(" "))
      .filter(([, , second]) => second === tip);
    if (!made.length) return fastForwarded(tip, since);
    const [[merged, before]] = made;
    return made.length === 1 ? { how: "merge commit", before, merged } : null;
  };

  const takeBack = async (name, merge) => {
    failTail(merge);
    const abort = await git(["merge", "--abort"]);
    log("merge", `failed: ${name} conflicts with ${workBranch}; merge --abort exit=${abort.code}`);
    if (!abort.code) return noteMerging(undefined);
    failTail(abort);
    return halt(
      `A merge of ${name} in the main checkout is neither done nor taken back: \`git merge --abort\` there.`,
    );
  };

  const seen = (name, made) => {
    if (made) return made;
    halt(
      `The merge of ${name} is not found as one step of ${workBranch} in the main checkout; look at \`git status\` and \`git log -3\` there.`,
    );
    return null;
  };

  return async function mergeBranch({ name, tip, before }) {
    const early = await whyMoved(before);
    if (early) return { waits: early };
    if (!(await git(["merge", "--ff-only", tip])).code)
      return seen(name, await fastForwarded(tip, before));
    const late = await whyMoved(before);
    if (late) return { waits: late };
    await noteMerging(tip);
    const message = `Merge ${name} into ${workBranch}`;
    const merge = await git(["merge", "--no-edit", "-m", message, tip]);
    if (merge.code) {
      await takeBack(name, merge);
      return null;
    }
    await noteMerging(undefined);
    return seen(name, await mergeMade(tip, before));
  };
}
