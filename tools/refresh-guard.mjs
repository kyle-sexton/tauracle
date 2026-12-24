import { readFileSync } from "node:fs";

/** The test commands the research claude may run. */
export const RESEARCH_COMMANDS = ["node --test tests/research.test.mjs", "npm test"];

const GIT_FLAGS =
  /^(--|-p|-s|-b|-\d+|--(stat|short|porcelain|oneline|name-only|name-status|cached|staged))$/;
/** A revision or a path inside the repository: no option, absolute path, home folder or way up, which git diff reads as a
 *  comparison of two files anywhere on the disk. */
const GIT_OPERAND = /^(?![-/~])(?![A-Za-z]:)(?!.*\.\.(\/|$))[\w.@^~/-]+$/;

/** True for a command the research claude may run: a test command or read-only git, alone and as written. This file is its
 *  PreToolUse hook (tools/refresh-claude.mjs) and ends with exit code 2 on every other command: Claude Code itself runs
 *  `cat` and `grep -r` without asking, and a page's text could ask for the API key in tauracle.config.json that way. */
export function researchCommand(command) {
  if (RESEARCH_COMMANDS.includes(command)) return true;
  const [git, verb, ...rest] = command.split(" ");
  return (
    git === "git" &&
    ["status", "diff", "log"].includes(verb) &&
    rest.every((w) => GIT_FLAGS.test(w) || GIT_OPERAND.test(w))
  );
}

if (import.meta.main) {
  const { tool_input: input } = JSON.parse(readFileSync(0, "utf8"));
  if (!researchCommand(input.command)) {
    console.error(
      `Refused. This session runs only these commands, each alone and exactly as written: ${RESEARCH_COMMANDS.map((c) => `\`${c}\``).join(", ")}, and read-only git status, git diff and git log.`,
    );
    process.exitCode = 2;
  }
}
