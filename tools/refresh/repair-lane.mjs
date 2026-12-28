import { protectedFiles, untrustedEnv } from "../refresh-claude.mjs";
import { listed } from "./git-paths.mjs";

const REPAIR_LANE = /-repair(-\d+)?$/;
const COMMIT = /^[0-9a-f]{40}$/;

export function untrustedLane(gitIn, worktree) {
  const env = untrustedEnv();
  return { env, lane: (args) => gitIn(worktree, args, env) };
}

export const laneHead = async (lane) => (await lane(["rev-parse", "HEAD"])).stdout.trim();

function whyProtected(files) {
  const refused = protectedFiles(files);
  return refused.length ? `it changes ${refused.join(", ")}, which no repair may` : null;
}

async function filesChanged(lane, ...range) {
  const diff = await lane(["diff", "--name-only", "-z", "--no-renames", ...range]);
  return diff.code
    ? { failed: diff, why: `its changes cannot be listed (exit=${diff.code})` }
    : { files: listed(diff) };
}

async function stageAll(lane, ...since) {
  const added = await lane(["add", "--all"]);
  return added.code
    ? { failed: added, why: `its changes are not staged (exit=${added.code})` }
    : filesChanged(lane, "--cached", ...since);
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
  const made = await filesChanged(lane, base, tip);
  return made.failed ? made : { why: whyProtected(made.files), tip, changed: made.files };
}

async function vetCommitted(lane, workBranch) {
  const made = await filesChanged(lane, "--merge-base", workBranch, "HEAD");
  return { failed: made.failed, why: made.why ?? whyProtected(made.files) };
}

async function commitVetted(lane, workBranch) {
  const head = await lane(["rev-parse", "--verify", "HEAD"]);
  const before = head.stdout.trim();
  if (head.code || !COMMIT.test(before))
    return { failed: head, why: `its commit is not known (exit=${head.code})` };
  const committed = await commitAsLeft(lane);
  if (committed.why) return committed;
  const { failed, why } = await vetCommitted(lane, workBranch);
  if (!why) return {};
  const undone = await lane(["reset", "--soft", before]);
  return undone.code
    ? {
        failed: undone,
        why: `${why}; its commit is not taken apart (exit=${undone.code})`,
      }
    : { failed, why };
}

async function commitAsLeft(lane) {
  const message = "chore(refresh): unfinished work of a run that was cut off";
  const committed = await lane(["commit", "-m", message]);
  return committed.code
    ? {
        failed: committed,
        why: `its changes are not committed (exit=${committed.code})`,
      }
    : {};
}

export async function commitUnfinished({ gitIn, worktree, workBranch }) {
  const { lane } = untrustedLane(gitIn, worktree);
  const status = await lane(["status", "--porcelain", "-z"]);
  if (status.code)
    return {
      failed: status,
      why: `its changes cannot be listed (exit=${status.code})`,
    };
  const isRepair = REPAIR_LANE.test(worktree);
  // Invariant: a refused commit that could not be undone leaves no change here, yet stays refused.
  if (!listed(status).length) return isRepair ? vetCommitted(lane, workBranch) : {};
  const staged = await stageAll(lane, "--merge-base", workBranch);
  if (staged.failed) return staged;
  if (!isRepair) return commitAsLeft(lane);
  const early = whyProtected(staged.files);
  return early ? { why: early } : commitVetted(lane, workBranch);
}
