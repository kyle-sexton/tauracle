const listed = (r) => r.stdout.split("\0").filter(Boolean);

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
    const tip = await commitOf(`refs/heads/${workBranch}`);
    if (tip !== at) return haltUnderNewer(at);
    if (on !== workBranch) return haltElsewhere(at, on);
    return halt(
      `${workBranch} in the main checkout still has a merge the run refused (${at.slice(0, 7)}); nothing is built, merged or published until it is out: take it out with \`git reset --keep ${back.slice(0, 7)}\` there, or merge it into ${workBranch} through a pull request to accept it.`,
    );
  };

  const backTo = async (refused) => {
    const { at, back } = refused;
    const short = back.slice(0, 7);
    await noteRefused(refused);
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
    if (moved.left) await noteRefused({ at, back, left: true });
    else await haltStillIn(refused);
    return `${workBranch} is not moved back to ${short} (exit=${moved.code})`;
  };

  const isLeftInPart = async ({ at, back, left }) => {
    if (!left) return false;
    const changed = await git(["diff", "--name-only", "-z", "--no-renames", back, at]);
    const status = await git(["status", "--porcelain", "-z", "--no-renames"]);
    if (changed.code || status.code) return true;
    const dirty = new Set(listed(status).map((entry) => entry.slice(3)));
    return listed(changed).some((path) => dirty.has(path));
  };
  const haltInPart = ({ at }) =>
    halt(
      `The main checkout still has files of the refused merge ${at.slice(0, 7)} that ${workBranch} does not have; look at \`git status\` there and restore or commit them.`,
    );

  return { backTo, haltStillIn, isLeftInPart, haltInPart };
}
