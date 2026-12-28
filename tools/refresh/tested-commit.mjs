export function commitTester({
  workBranch,
  headBranch,
  headCommit,
  offWork,
  plan,
  npmTest,
  passed,
  log,
}) {
  const whyMoved = async (sha) => {
    const on = await headBranch();
    if (on !== workBranch) return offWork(on);
    return (await headCommit()) === sha ? null : `${workBranch} here has another commit now`;
  };

  const testOnce = async (step, sha) => {
    const planned = await plan();
    const early = await whyMoved(sha);
    if (early) return { ok: false, sha, why: early };
    if (!planned) return { ok: false, sha, why: "plan.mjs fails" };
    const tested = await npmTest(step);
    const why = await whyMoved(sha);
    return why ? { ok: false, sha, why } : { ...tested, sha, why: "tests fail" };
  };

  const testCommit = async (step, sha) => {
    let tested = await testOnce(step, sha);
    if (!tested.ok && (await headBranch()) === workBranch) {
      const now = await headCommit();
      if (now !== sha) {
        log(step, `${tested.why}, so what was tested is not known; ${now.slice(0, 7)} is tested`);
        tested = await testOnce(step, now);
      }
    }
    if (tested.ok) await passed(tested.sha);
    return tested;
  };

  return { whyMoved, testCommit };
}
