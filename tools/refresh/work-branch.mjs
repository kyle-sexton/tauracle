export function workBranchWatch({ workBranch, headBranch, headCommit, fail, note }) {
  let isNoted = false;
  const offWork = (head) => {
    const on = head || "a detached HEAD";
    if (!isNoted) {
      isNoted = true;
      fail("branch");
      note(
        `The main checkout is on ${on}, not ${workBranch}: nothing is committed, merged or published until \`git switch ${workBranch}\` there.`,
      );
    }
    return `this checkout is on ${on}, not ${workBranch}`;
  };
  const whyOffWork = async () => {
    const on = await headBranch();
    return on === workBranch ? null : offWork(on);
  };
  const whyMoved = async (sha) => {
    const off = await whyOffWork();
    if (off) return off;
    return (await headCommit()) === sha ? null : `${workBranch} here has another commit now`;
  };
  const noteAgain = () => {
    isNoted = false;
  };
  return { offWork, whyOffWork, whyMoved, noteAgain };
}
