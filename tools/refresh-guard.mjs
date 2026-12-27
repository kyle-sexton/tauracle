import { readFileSync } from "node:fs";

export const RESEARCH_COMMANDS = ["node --test tests/research.test.mjs", "npm test"];

const GIT_FLAGS =
  /^(--|-p|-s|-b|-\d+|--(stat|short|porcelain|oneline|name-only|name-status|cached|staged))$/;
const GIT_OPERAND = /^(?![-/~])(?![A-Za-z]:)(?!.*\.\.(\/|$))[\w.@^~/-]+$/;

export function researchCommand(command) {
  if (RESEARCH_COMMANDS.includes(command)) return true;
  const [git, verb, ...rest] = command.split(" ");
  return (
    git === "git" &&
    ["status", "diff", "log"].includes(verb) &&
    rest.every((w) => GIT_FLAGS.test(w) || GIT_OPERAND.test(w))
  );
}

const MINUTE = 60000;

export function clockContext(startedAt, deadlineAt, now = Date.now()) {
  const start = Date.parse(startedAt);
  const end = Date.parse(deadlineAt);
  if (!Number.isFinite(start) || !Number.isFinite(end)) return null;
  const elapsed = Math.max(0, Math.floor((now - start) / MINUTE));
  const remaining = Math.max(0, Math.floor((end - now) / MINUTE));
  return `Session clock: ${elapsed} min elapsed, ${remaining} min remaining (started ${startedAt}, deadline ${deadlineAt}).`;
}

if (import.meta.main) {
  const { tool_input: input } = JSON.parse(readFileSync(0, "utf8"));
  if (researchCommand(input.command)) {
    const [startedAt, deadlineAt] = process.argv.slice(2);
    const context = clockContext(startedAt, deadlineAt);
    if (context)
      process.stdout.write(
        `${JSON.stringify({
          hookSpecificOutput: {
            hookEventName: "PreToolUse",
            additionalContext: context,
          },
        })}\n`,
      );
  } else {
    console.error(
      `Refused. This session runs only these commands, each alone and exactly as written: ${RESEARCH_COMMANDS.map((c) => `\`${c}\``).join(", ")}, and read-only git status, git diff and git log.`,
    );
    process.exitCode = 2;
  }
}
