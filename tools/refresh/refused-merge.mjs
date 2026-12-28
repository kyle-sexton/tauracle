const NOT_AN_ANCESTOR = 1;

export function refusedMerges({
  git,
  commitOf,
  headBranch,
  workBranch,
  moveBranch,
  gameRunning,
  onGameWait,
  noteRefused,
  halt,
  failTail,
}) {
  const WORK_REF = `refs/heads/${workBranch}`;
  const haltUnderNewer = (at) =>
    halt(
      `${workBranch} still has the refused merge ${at.slice(0, 7)} under newer commits; take it out, or merge it into ${workBranch} through a pull request to accept it.`,
    );
  const haltElsewhere = (at, on) =>
    halt(
      `${workBranch} still has the refused merge ${at.slice(0, 7)}, and the main checkout is on ${on || "a detached HEAD"}; \`git switch ${workBranch}\` there, and the next run takes it out.`,
    );

  const haltStillIn = async ({ at, back }) => {
    const on = await headBranch();
    const tip = await commitOf(WORK_REF);
    if (tip !== at) return haltUnderNewer(at);
    if (on !== workBranch) return haltElsewhere(at, on);
    return halt(
      `${workBranch} in the main checkout still has a merge the run refused (${at.slice(0, 7)}); nothing is built, merged or published until it is out: take it out with \`git reset --keep ${back.slice(0, 7)}\` there, or merge it into ${workBranch} through a pull request to accept it.`,
    );
  };

  const isGone = async (at) =>
    (await git(["merge-base", "--is-ancestor", at, WORK_REF])).code === NOT_AN_ANCESTOR;

  const takeOut = async (refused) => {
    const { at, back } = refused;
    const short = back.slice(0, 7);
    if (gameRunning()) {
      onGameWait();
      halt(
        `${workBranch} in the main checkout has a merge the run refused (${at.slice(0, 7)}); Wow.exe is running, so it stays until a run with the game closed takes it out.`,
      );
      return `the move back to ${short} waits for the game to close`;
    }
    const moved = await moveBranch(at, back);
    if (!moved.code) {
      await noteRefused(undefined);
      return `${workBranch} is back at ${short}`;
    }
    failTail(moved);
    if (!moved.left) await haltStillIn(refused);
    return `${workBranch} is not moved back to ${short} (exit=${moved.code})`;
  };

  const backTo = async (refused) => {
    await noteRefused(refused);
    if (!(await isGone(refused.at))) return { isGone: false, said: await takeOut(refused) };
    await noteRefused(undefined);
    return {
      isGone: true,
      said: `${workBranch} no longer holds ${refused.at.slice(0, 7)}`,
    };
  };

  return { backTo, haltStillIn };
}
