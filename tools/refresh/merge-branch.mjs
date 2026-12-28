import { outputLines } from "../refresh-main.mjs";

export function branchMerger({
  git,
  commitOf,
  headCommit,
  workBranch,
  noteMerging,
  log,
  halt,
  failTail,
}) {
  const mergeOf = async (tip, since) => {
    const commits = await git(["rev-list", "--parents", `${since}..HEAD`]);
    const made = outputLines(commits)
      .map((line) => line.split(" "))
      .find(([, , second]) => second === tip);
    if (made) return { before: made[1], merged: made[0] };
    return (await headCommit()) === tip ? { before: since, merged: tip } : null;
  };

  return async function mergeBranch(branch) {
    const tip = await commitOf(branch);
    const before = await headCommit();
    if (!(await git(["merge", "--ff-only", branch])).code) {
      const merged = (await headCommit()) === before ? before : tip;
      return { how: "fast-forward", before, merged };
    }
    await noteMerging(tip);
    const m = await git(["merge", "--no-edit", branch]);
    if (m.code) {
      failTail(m);
      const abort = await git(["merge", "--abort"]);
      log(
        "merge",
        `failed: ${branch} conflicts with ${workBranch}; merge --abort exit=${abort.code}`,
      );
      if (abort.code) {
        failTail(abort);
        halt(
          `A merge of ${branch} in the main checkout is neither done nor taken back: \`git merge --abort\` there.`,
        );
        return null;
      }
    }
    await noteMerging(undefined);
    if (m.code) return null;
    const made = await mergeOf(tip, before);
    if (made) return { how: "merge commit", ...made };
    halt(
      `The merge of ${branch} is not found on what the main checkout has now; look at \`git log -3\` there.`,
    );
    return null;
  };
}
