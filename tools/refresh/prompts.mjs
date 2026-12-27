import { readFileSync } from "node:fs";
import { join } from "node:path";

import { fillAll, fillPrompt } from "../refresh-claude.mjs";

const template = (name) =>
  readFileSync(join(import.meta.dirname, "..", `refresh-${name}-prompt.md`), "utf8");

const LOADED_WITH_THE_CODE = {
  research: template("research"),
  repair: template("repair"),
  review: template("review"),
};

export const researchPrompt = (given) => fillPrompt(LOADED_WITH_THE_CODE.research, given, fillAll);
export const repairPrompt = (given) => fillAll(LOADED_WITH_THE_CODE.repair, given);
export const reviewPrompt = (given) => fillAll(LOADED_WITH_THE_CODE.review, given);
