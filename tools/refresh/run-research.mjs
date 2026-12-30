import { cpSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { byCodeUnit } from "../order.mjs";
import { pickResearch } from "../plan.mjs";
import { updateLedger } from "../refresh.mjs";
import { claudeArgs, researchReport } from "../refresh-claude.mjs";
import { researchPrompt } from "./prompts.mjs";
import { commitPaths } from "./worktree-outputs.mjs";

const halves = (group) =>
  group.length < 2
    ? []
    : [group.slice(0, Math.ceil(group.length / 2)), group.slice(Math.ceil(group.length / 2))];

function researchRejectReason(f, { named, finished, live, liveDir, textOf }) {
  if (!named.includes(f)) return "no page of this run names it";
  if (finished && !finished.has(f)) return "claude stopped before it was done with it";
  try {
    if (textOf(join(liveDir, f)) !== null && !live(f))
      return "its asOf is older than the tracked file's";
  } catch (error) {
    return error.message;
  }
  return null;
}

function makePlacer({ ctx, RESEARCH_DIR, textOf, tracked, getLane }) {
  return (group) => {
    const lane = getLane();
    for (const f of group)
      if (!tracked.has(f)) tracked.set(f, textOf(join(lane.worktree, RESEARCH_DIR, f)));
    for (const [f, text] of tracked) {
      const to = join(lane.worktree, RESEARCH_DIR, f);
      if (group.includes(f)) cpSync(join(ctx.liveDir, f), to);
      else if (text === null) rmSync(to, { force: true });
      else writeFileSync(to, text);
    }
  };
}

export function createResearchRunner(deps) {
  const {
    ctx,
    repo,
    workBranch,
    promptPath,
    claudeExtra,
    RESEARCH_DIR,
    RESEARCH_STARTS,
    RESEARCH_MS,
    RETRY_MS,
    RESEARCH_TESTS_MAX,
    HOUR,
    within,
    windowFor,
    day,
    trailers,
    log,
    fail,
    failTail,
    textOf,
    touchedResearch,
    undoResearch,
    openLane,
    prepareWorktree,
    removeLane,
    npmTest,
    session,
    gitIn,
    land,
    gameRunning,
    node,
    setPending,
  } = deps;

  const vetResearch = (named, finished, refused) => {
    const live = (f) => pickResearch({ research: `${RESEARCH_DIR}${f}` }, ctx).from === "live";
    for (const f of touchedResearch()) {
      const why = researchRejectReason(f, { named, finished, live, liveDir: ctx.liveDir, textOf });
      if (!why) continue;
      undoResearch(f);
      refused.add(f);
      log("verify", `failed: claude's ${f} is put back: ${why}`);
      fail("verify");
    }
    return named.filter(
      (f) =>
        !refused.has(f) &&
        ![null, textOf(join(repo, RESEARCH_DIR, f))].includes(textOf(join(ctx.liveDir, f))) &&
        live(f),
    );
  };

  const testCandidateFiles = async (state) => {
    if (!state.lane) {
      state.lane = await openLane("", workBranch);
      if (!state.lane.code) prepareWorktree(state.lane.worktree, repo);
    }
    if (state.lane.code) return false;
    state.last = await state.tryFiles(state.names);
    if (!state.passes(state.last)) state.baseline ??= await state.tryFiles([]);
    if (state.passes(state.last)) state.good = state.names;
    return true;
  };

  const writeResearchPrompt = (start, pages, state) => {
    mkdirSync(dirname(promptPath), { recursive: true });
    const researchTime = within(state.last ? RETRY_MS : RESEARCH_MS, 2 * HOUR);
    const researchWindow = windowFor(researchTime);
    writeFileSync(
      promptPath,
      researchPrompt({
        repo,
        date: day(),
        ...researchWindow,
        pages,
        cacheRoot: ctx.cacheRoot,
        failures: state.last?.text,
      }),
    );
    log(
      "claude",
      `pages=${pages.length}${state.last ? ` start=${start}, with the failing tests` : ""}`,
    );
    return { researchTime, researchWindow };
  };

  const runSingleAttempt = async ({ start, claude, pages, named, state }) => {
    const { researchTime, researchWindow } = writeResearchPrompt(start, pages, state);
    const r = await session("claude", claude, claudeArgs(promptPath, claudeExtra, researchWindow), {
      cwd: repo,
      timeout: researchTime,
    });
    const report = researchReport(r.text);
    for (const f of report.files) state.done.add(f);
    for (const url of report.unread) state.unread.add(url);
    if (r.code) fail("claude");
    state.names = vetResearch(named, r.code ? state.done : null, state.refused);
    if (!state.names.length) return false;
    if (!(await testCandidateFiles(state))) return false;
    return !r.code;
  };

  const runAttempts = async ({ claude, pages, named, state }) => {
    for (let start = 1; start <= RESEARCH_STARTS && !state.good.length; start += 1) {
      if (!(await runSingleAttempt({ start, claude, pages, named, state }))) break;
    }
  };

  const bisectFailures = async (state) => {
    if (!state.names.length || state.good.length || state.lane.code) return;
    fail("verify", state.last.names);
    const blamed = state.names.filter((f) => state.last.text.includes(f));
    const rest = state.names.filter((f) => !blamed.includes(f));
    const queue = blamed.length && rest.length ? [rest] : halves(state.names);
    while (queue.length && state.runs < RESEARCH_TESTS_MAX) {
      const group = queue.shift();
      if (state.passes(await state.tryFiles([...state.good, ...group])))
        state.good = [...state.good, ...group];
      else queue.unshift(...halves(group));
    }
  };

  const commitVerifiedLane = async (state) => {
    if (!state.lane || state.lane.code) return;
    state.place(state.good);
    if (!state.good.length) {
      await removeLane(state.lane, state.lane.base);
      return;
    }
    const label = state.good.length > 3 ? `${state.good.length} files` : state.good.join(", ");
    const committed = await commitPaths(
      gitIn,
      state.lane.worktree,
      state.good.map((f) => `${RESEARCH_DIR}${f}`),
      [`chore(research): refresh ${label} ${day()}`, trailers()],
    );
    if (!committed.code) return;
    failTail(committed);
    log("verify", `failed: ${state.lane.branch} not committed (exit=${committed.code})`);
    for (const f of state.good) {
      undoResearch(f);
      state.refused.add(f);
    }
    state.good = [];
  };

  const rejectBadFiles = (state) => {
    for (const f of state.names) {
      if (state.good.includes(f)) continue;
      undoResearch(f);
      state.refused.add(f);
      const reason = state.lane.code ? "no worktree to test" : "npm test fails with";
      log("verify", `failed: ${reason} claude's ${f}; it is put back`);
    }
  };

  const finalizeResearch = async (pages, state) => {
    const open = (f) => state.refused.has(f) || !(state.good.includes(f) || state.done.has(f));
    const cut = (keep) =>
      pages
        .map((p) => ({ url: p.url, files: p.files.filter((f) => keep(p, basename(f))) }))
        .filter((p) => p.files.length);
    const left = cut((p, f) => state.unread.has(p.url) || open(f));
    if (state.unread.size) log("claude", `could not read ${[...state.unread].join(", ")}`);
    if (left.length) {
      log("claude", `failed: ${left.length} page(s) stay pending for the next run`);
      fail("claude");
    }
    if (!state.good.length) {
      if (!left.length) log("verify", "nothing to merge: no research file changed");
      await setPending(ctx, left);
      return undefined;
    }
    const entry = {
      branch: state.lane.branch,
      worktree: state.lane.worktree,
      pages: cut((_p, f) => state.good.includes(f)),
    };
    await updateLedger(ctx, { pendingResearch: left, pendingMerge: entry });
    const landed = await land(entry);
    if (landed.outcome === "waiting") {
      log("merge", `${state.lane.branch} waits for the next run`);
      if (!gameRunning()) await node("plan", "plan.mjs");
    }
    return landed.tests && { entry, tests: landed.tests };
  };

  const readPages = async (claude, pages) => {
    const named = [...new Set(pages.flatMap((p) => p.files.map((f) => basename(f))))].sort(
      byCodeUnit,
    );
    const tracked = new Map();
    const state = {
      done: new Set(),
      unread: new Set(),
      refused: new Set(),
      lane: null,
      runs: 0,
      baseline: null,
      names: [],
      good: [],
      last: null,
    };
    state.place = makePlacer({ ctx, RESEARCH_DIR, textOf, tracked, getLane: () => state.lane });
    state.tryFiles = (group) => {
      state.runs += 1;
      state.place(group);
      return npmTest("verify", state.lane.worktree);
    };
    state.passes = (r) =>
      r.ok ||
      (!(state.baseline?.ok ?? true) &&
        r.names.length > 0 &&
        r.names.every((n) => state.baseline.names.includes(n)));

    await runAttempts({ claude, pages, named, state });
    await bisectFailures(state);
    rejectBadFiles(state);
    await commitVerifiedLane(state);
    return finalizeResearch(pages, state);
  };

  return { readPages };
}
