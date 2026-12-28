import { protectedFiles, untrustedEnv } from "../refresh-claude.mjs";
import { outputLines } from "../refresh-main.mjs";

const REPAIR_LANE = /-repair(-\d+)?$/;

export function untrustedLane(gitIn, worktree) {
  const env = untrustedEnv();
  return { env, lane: (args) => gitIn(worktree, args, env) };
}

export const laneHead = async (lane) => (await lane(["rev-parse", "HEAD"])).stdout.trim();

function whyProtected(files) {
  const refused = protectedFiles(files);
  return refused.length ? `it changes ${refused.join(", ")}, which no repair may` : null;
}

async function stageAll(lane, ...since) {
  const added = await lane(["add", "--all"]);
  if (added.code) return { failed: added, why: `its changes are not staged (exit=${added.code})` };
  const listed = await lane(["diff", "--name-only", "--no-renames", "--cached", ...since]);
  return listed.code
    ? { failed: listed, why: `its changes cannot be listed (exit=${listed.code})` }
    : { files: outputLines(listed) };
}

export async function commitRepair({ lane, worktree, base, what, trailers }) {
  const kept = `and stays in ${worktree}`;
  const said = (await lane(["log", "--format=%B", `${base}..HEAD`])).stdout.trim().slice(0, 4000);
  const reset = await lane(["reset", "--soft", base]);
  if (reset.code)
    return { failed: reset, why: `its commits are not taken apart (exit=${reset.code})` };
  const staged = await stageAll(lane, base);
  if (staged.failed) return { ...staged, why: `${staged.why}; it is not committed ${kept}` };
  const early = whyProtected(staged.files);
  if (early) return { why: `${early}; it is not committed ${kept}` };
  if (staged.files.length) {
    const messages = [`fix: repair ${what}`, said || "No commit message was left.", trailers];
    const committed = await lane(["commit", ...messages.flatMap((m) => ["-m", m])]);
    if (committed.code)
      return {
        failed: committed,
        why: `its change is not committed (exit=${committed.code}) ${kept}`,
      };
  }
  const tip = await laneHead(lane);
  const diff = await lane(["diff", "--name-only", "--no-renames", base, tip]);
  if (diff.code) return { failed: diff, why: `its changes cannot be listed (exit=${diff.code})` };
  const changed = outputLines(diff);
  return { why: whyProtected(changed), tip, changed };
}

export async function commitUnfinished({ gitIn, worktree, workBranch }) {
  const { lane } = untrustedLane(gitIn, worktree);
  if (!(await lane(["status", "--porcelain"])).stdout.trim()) return {};
  const staged = await stageAll(lane, "--merge-base", workBranch);
  if (staged.failed) return staged;
  const why = REPAIR_LANE.test(worktree) ? whyProtected(staged.files) : null;
  if (why) return { why };
  await lane(["commit", "-m", "chore(refresh): unfinished work of a run that was cut off"]);
  return {};
}
