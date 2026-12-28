import { readFileSync } from "node:fs";
import { join } from "node:path";

import { fillAll, fillPrompt } from "../refresh-claude.mjs";

function load(name) {
  try {
    return {
      text: readFileSync(join(import.meta.dirname, "..", `refresh-${name}-prompt.md`), "utf8"),
    };
  } catch (error) {
    return { error };
  }
}

const LOADED_WITH_THE_CODE = {
  research: load("research"),
  repair: load("repair"),
  review: load("review"),
};

function promptTemplate(name) {
  const { text, error } = LOADED_WITH_THE_CODE[name];
  if (error)
    throw new Error(`the ${name} prompt is not read: ${error.message}`, {
      cause: error,
    });
  return text;
}

export const researchPrompt = (given) => fillPrompt(promptTemplate("research"), given, fillAll);
export const repairPrompt = (given) => fillAll(promptTemplate("repair"), given);
export const reviewPrompt = (given) => fillAll(promptTemplate("review"), given);
