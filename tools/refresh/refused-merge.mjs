export function refusedMerges({
  git,
  headCommit,
  workBranch,
  gameRunning,
  onGameWait,
  noteRefused,
  halt,
  fail,
  failTail,
  noteOnce,
}) {
  const haltUnderNewer = (at) =>
    halt(
      `${workBranch} still has the refused merge ${at.slice(0, 7)} under newer commits; take it out, or merge it into ${workBranch} through a pull request to accept it.`,
    );

  const resetKeepingStaged = async (commit) => {
    const staged = await git(["diff", "--cached", "--name-only", "-z", "--no-renames"]);
    if (staged.code) return staged;
    const paths = staged.stdout.split("\0").filter(Boolean);
    if (!paths.length) return git(["reset", "--keep", commit]);
    const index = await git(["write-tree"]);
    if (index.code) return index;
    const back = await git(["reset", "--keep", commit]);
    if (back.code) return back;
    const tree = index.stdout.trim();
    const literal = paths.map((path) => `:(literal)${path}`);
    const restaged = await git(["restore", `--source=${tree}`, "--staged", "--", ...literal]);
    if (restaged.code) {
      failTail(restaged);
      fail("merge");
      noteOnce(
        `What was staged in the main checkout is no longer staged; it is in the tree ${tree} there.`,
      );
    }
    return back;
  };

  const backTo = async (refused) => {
    const { at, back: commit } = refused;
    await noteRefused(refused);
    if (gameRunning()) {
      onGameWait();
      halt(
        `${workBranch} in the main checkout has a merge the run refused (${at.slice(0, 7)}); Wow.exe is running, so it stays until a run with the game closed takes it out.`,
      );
      return `reset --keep ${commit} waits for the game to close`;
    }
    if ((await headCommit()) !== at) {
      haltUnderNewer(at);
      return `reset --keep ${commit} would drop newer commits`;
    }
    await git(["update-index", "-q", "--refresh"]);
    const back = await resetKeepingStaged(commit);
    if (back.code || (await headCommit()) !== commit) {
      failTail(back);
      halt(
        `${workBranch} in the main checkout still has a merge the run refused (${at.slice(0, 7)}); nothing is built, merged or published until it is out: take it out with \`git reset --keep ${commit.slice(0, 7)}\` there, or merge it into ${workBranch} through a pull request to accept it.`,
      );
    } else await noteRefused(undefined);
    return `reset --keep ${commit} exit=${back.code}`;
  };

  return { backTo, haltUnderNewer };
}
