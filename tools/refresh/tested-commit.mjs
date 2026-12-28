export function commitTester({
  workBranch,
  headBranch,
  headCommit,
  isIn,
  whyMoved,
  plan,
  npmTest,
  passed,
  log,
}) {
  const testOnce = async (step, sha) => {
    const planned = await plan();
    const early = await whyMoved(sha);
    if (early) return { ok: false, sha, why: early };
    if (!planned) return { ok: false, sha, why: "plan.mjs fails" };
    const tested = await npmTest(step);
    const why = await whyMoved(sha);
    return why ? { ok: false, sha, why } : { ...tested, sha, why: "tests fail" };
  };

  const testWith = async (step, sha, mayReplace) => {
    let tested = await testOnce(step, sha);
    if (!tested.ok && (await headBranch()) === workBranch) {
      const now = await headCommit();
      if (now !== sha) {
        if (!(await mayReplace(now)))
          return {
            ok: false,
            sha,
            why: `${workBranch} here has another commit now, without ${sha.slice(0, 7)}`,
          };
        log(step, `${tested.why}, so what was tested is not known; ${now.slice(0, 7)} is tested`);
        tested = await testOnce(step, now);
      }
    }
    if (tested.ok) await passed(tested.sha);
    return tested;
  };

  return {
    testCommit: (step, sha) => testWith(step, sha, () => true),
    testMerge: (step, merged) => testWith(step, merged, (now) => isIn(merged, now)),
  };
}
