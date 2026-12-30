import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

import { repairArgs, reviewArgs, reviewVerdict } from "../refresh-claude.mjs";
import { proposeRepair } from "../refresh-main.mjs";
import { repairPrompt, reviewPrompt } from "./prompts.mjs";
import { commitRepair, laneHead, untrustedLane } from "./repair-lane.mjs";

function writeWorkFile(worktree, name, body) {
  const path = join(worktree, ".work", name);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, body);
  return path;
}

function buildRepairBody({ what, day, changed, tests, verdictWhy, changedTests }) {
  return [
    "## Summary",
    "",
    `A repair of ${what}, which a headless claude wrote in the nightly refresh of ${day}. It changes:`,
    "",
    ...changed.map((f) => `- \`${f}\``),
    "",
    "The tests it fixes:",
    "",
    tests,
    "",
    "## Evidence",
    "",
    `The full tests passed with it in the runner's worktree, and a second claude, shown the diff, judged it sound: ${verdictWhy}`,
    ...(changedTests.length
      ? ["", `It changes tests; look at them: ${changedTests.join(", ")}.`]
      : []),
    "",
    "Refs: #31",
  ].join("\n");
}

function createRepairVerifier(deps) {
  const {
    hasStore,
    BUILD_CHAIN,
    tool,
    npmTest,
    within,
    REVIEW_MS,
    HOUR,
    windowFor,
    session,
    claudeExtra,
  } = deps;
  const checkBuildChain = async (worktree, env) => {
    if (!hasStore(worktree)) return null;
    for (const [step, ...command] of [["data", "data.mjs"], ...BUILD_CHAIN]) {
      if ((await tool(worktree, `repair-${step}`, command[0], command.slice(1), { env })).code)
        return `node tools/${command.join(" ")} fails on it`;
    }
    return null;
  };
  return async ({ worktree, env, lane, base, tip, what, tests, changed, names, claude }) => {
    const buildErr = await checkBuildChain(worktree, env);
    if (buildErr) return { ok: false, why: buildErr };
    if (!(await npmTest("repair", worktree, { mustRun: names, env })).ok)
      return { ok: false, why: "npm test fails on it" };
    const patch = await lane(["diff", base, tip]);
    if (patch.code) return { ok: false, why: `its changes cannot be shown (exit=${patch.code})` };
    writeWorkFile(worktree, "repair.diff", patch.stdout);
    const reviewTime = within(REVIEW_MS, HOUR);
    const prompt = writeWorkFile(
      worktree,
      "review-prompt.md",
      reviewPrompt({
        what,
        ...windowFor(reviewTime),
        tests,
        files: changed.map((f) => `- ${f}`).join("\n"),
      }),
    );
    const judged = await session("review", claude, reviewArgs(prompt, claudeExtra), {
      cwd: worktree,
      timeout: reviewTime,
    });
    const verdict = judged.code
      ? { sound: false, why: `the review ended with exit=${judged.code}` }
      : reviewVerdict(judged.text);
    return verdict.sound
      ? { ok: true, verdict }
      : { ok: false, why: `it is not judged sound: ${verdict.why}` };
  };
}

function createRepairPublisher(deps) {
  const {
    git,
    gh,
    log,
    fail,
    failTail,
    sleep,
    workBranch,
    upstream,
    commitOf,
    mergeOnto,
    commitOnto,
    whyOffWork,
    day,
    notes,
    heldBranches,
    dropWorktree,
    dropBranch,
  } = deps;

  const pushRepairCommit = async ({ lane, branch, base, tip, what }) => {
    const fetched = await git(["fetch", "origin", workBranch]);
    if (fetched.code) {
      failTail(fetched);
      return { why: `${upstream} is not fetched (exit=${fetched.code})` };
    }
    const theirs = await commitOf(upstream);
    const onto = await mergeOnto(theirs, base, tip);
    if (onto.code) {
      failTail(onto);
      return { why: `it does not apply to ${upstream}` };
    }
    const message =
      (await lane(["log", "-1", "--format=%B", tip])).stdout.trim() || `fix: repair ${what}`;
    const made = await commitOnto(theirs, onto, message);
    if (made.code) {
      failTail(made);
      return { why: `it is not committed onto ${upstream} (exit=${made.code})` };
    }
    const off = await whyOffWork();
    if (off) return { why: off };
    const sha = made.stdout.trim();
    const pushed = await git(["push", "origin", `${sha}:refs/heads/${branch}`]);
    if (pushed.code) {
      failTail(pushed);
      return { why: `git push of ${branch} exit=${pushed.code}` };
    }
    return { sha };
  };

  return async ({ opened, lane, branch, base, tip, what, tests, changed, verdict, hold }) => {
    const pushed = await pushRepairCommit({ lane, branch, base, tip, what });
    if (pushed.why) return hold(pushed.why);
    const changedTests = changed.filter((f) => f.startsWith("tests/"));
    const body = buildRepairBody({
      what,
      day: day(),
      changed,
      tests,
      verdictWhy: verdict.why,
      changedTests,
    });
    const pr = await proposeRepair({
      gh,
      log,
      sleep,
      base: workBranch,
      branch,
      sha: pushed.sha,
      title: `fix(refresh): repair ${what}`,
      body,
    });
    if (!pr.url) {
      const dropped = await git(["push", "origin", "--delete", branch]);
      return hold(`${pr.why}; its branch on origin is deleted (exit=${dropped.code})`);
    }
    const judgedSound = `A second claude judged it sound: ${verdict.why}${changedTests.length ? ` It changes tests; look at them: ${changedTests.join(", ")}.` : ""}`;
    await dropWorktree(opened);
    if (!pr.merged) {
      log("repair", `failed: ${pr.why}; ${branch} waits for review in ${pr.url}`);
      fail("repair");
      const unlabeled = pr.labeled
        ? ""
        : ` The needs-review label is not on it (gh pr edit exit=${pr.labelCode}); add it there.`;
      notes.push(
        `A repair waits for review: ${pr.url} (${pr.why}). It changes ${changed.join(", ")}. ${judgedSound}${unlabeled}`,
      );
      return undefined;
    }
    log("repair", `${branch} merged in ${pr.url}`);
    notes.push(`A repair merged: ${pr.url} (${changed.join(", ")}). ${judgedSound}`);
    if (!(await dropBranch(branch, tip))) heldBranches.push(branch);
    return "merged";
  };
}

export function createRepairRunner(deps) {
  const {
    repo,
    workBranch,
    claudeExtra,
    deadline,
    REPAIRS_MAX,
    REPAIR_MS,
    HOUR,
    now,
    within,
    windowFor,
    trailers,
    log,
    failTail,
    heldBranches,
    findClaudePath,
    openLane,
    dropWorktree,
    dropBranch,
    removeLane,
    prepareRepair,
    hideResearch,
    session,
    git,
    gitIn,
    failurePlaces,
    mergeWaits,
    sync,
    takeHeldBack,
    settle,
  } = deps;
  const verifyRepair = createRepairVerifier(deps);
  const publishRepair = createRepairPublisher(deps);
  let repairs = 0;
  const triedTests = new Set();

  const skipRepairReason = async (names) => {
    if (repairs >= REPAIRS_MAX) return { why: `${REPAIRS_MAX} repairs ran already` };
    if (names.length && names.every((n) => triedTests.has(n)))
      return { why: "a repair already failed on these tests" };
    if (deadline - now().getTime() < REPAIR_MS + HOUR)
      return { why: "too little of the run is left" };
    const claude = await findClaudePath();
    return claude ? { claude } : { why: "no claude executable" };
  };

  const runRepairSession = async ({ worktree, lane, base, claude, what, tests, text }) => {
    const repairTime = within(REPAIR_MS, HOUR);
    const places =
      failurePlaces(text)
        .map((p) => `- ${p}`)
        .join("\n") || "- none named";
    const prompt = writeWorkFile(
      worktree,
      "repair-prompt.md",
      repairPrompt({ what, ...windowFor(repairTime), tests, places }),
    );
    const worked = await session("repair", claude, repairArgs(prompt, claudeExtra), {
      cwd: worktree,
      timeout: repairTime,
    });
    const committed = await commitRepair({ lane, worktree, base, what, trailers: trailers() });
    if (committed.failed) failTail(committed.failed);
    return { worked, committed };
  };

  const repair = async ({ from, what, names, text }) => {
    const skip = (why) => {
      log("repair", `skipped: ${why}`);
    };
    const gate = await skipRepairReason(names);
    if (gate.why) return skip(gate.why);
    repairs += 1;
    for (const n of names) triedTests.add(n);
    const opened = await openLane("-repair", from);
    const { branch, worktree, code: failed } = opened;
    if (failed) return skip(`${branch} has no worktree (exit=${failed})`);
    const { env, lane } = untrustedLane(gitIn, worktree);
    const base = await laneHead(lane);
    const hold = async (why) => {
      log("repair", `failed: ${why}; ${branch} is held`);
      heldBranches.push(branch);
      await dropWorktree(opened);
    };
    try {
      await prepareRepair(worktree, repo);
      await hideResearch(worktree, lane);
    } catch (error) {
      return hold(`its worktree is not ready: ${error.message}`);
    }
    const tests = names.map((n) => `- ${n}`).join("\n") || "- none: the command itself fails";
    log("repair", `${branch} for ${what}, ${names.length} failing test(s)`);
    const { worked, committed } = await runRepairSession({
      worktree,
      lane,
      base,
      claude: gate.claude,
      what,
      tests,
      text,
    });
    if (committed.why) return hold(committed.why);
    if (!committed.changed.length) {
      log("repair", `failed: claude (exit=${worked.code}) changed nothing`);
      await removeLane(opened, base);
      return undefined;
    }
    const verified = await verifyRepair({
      worktree,
      env,
      lane,
      base,
      tip: committed.tip,
      what,
      tests,
      changed: committed.changed,
      names,
      claude: gate.claude,
    });
    if (!verified.ok) return hold(verified.why);
    return publishRepair({
      opened,
      lane,
      branch,
      base,
      tip: committed.tip,
      what,
      tests,
      changed: committed.changed,
      verdict: verified.verdict,
      hold,
    });
  };

  let rebuiltAfterRepair = false;
  const settleRepaired = async (held, outputs) => {
    if (rebuiltAfterRepair) return null;
    rebuiltAfterRepair = true;
    const wait = await mergeWaits();
    if (wait) {
      log("repair", `waits: ${workBranch} here takes the repair in at a later sync; ${wait}`);
      return null;
    }
    if (!(await sync())) {
      log("repair", `waits: ${workBranch} here takes the repair in at a later sync`);
      return null;
    }
    if (!held) return settle([]);
    const back = await takeHeldBack(held, outputs);
    if (back.code) {
      failTail(back);
      log(
        "repair",
        `failed: ${held.branch}'s outputs are not put back (exit=${back.code}); they wait there`,
      );
      return null;
    }
    const again = await settle(outputs);
    const landed =
      again.fixed && !(await git(["diff", "--quiet", held.sha, "HEAD", "--", ...held.files])).code;
    if (landed && (await dropBranch(held.branch, held.sha)))
      heldBranches.splice(heldBranches.indexOf(held.branch), 1);
    return again;
  };

  return { repair, settleRepaired };
}
