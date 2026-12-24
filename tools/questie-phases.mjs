import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { readGlobals } from "./lua.mjs";

const phaseFile = (questieDir, name) =>
  join(questieDir, "Database", "Corrections", "ContentPhases", name);
const LOADER =
  "local modules = {} QuestieLoader = {} function QuestieLoader:CreateModule(n) modules[n] = modules[n] or {} return modules[n] end QuestieLoader.ImportModule = QuestieLoader.CreateModule";

export const phaseLua = (questieDir) =>
  ["ContentPhases.lua", "Forever.lua"]
    .map(
      (name) =>
        `do ${readFileSync(phaseFile(questieDir, name), "utf8").replace(/^\uFEFF/, "")}\nend`,
    )
    .join("\n");

export async function laterPhaseQuests(questieDir) {
  if (!existsSync(phaseFile(questieDir, "Forever.lua"))) return [];
  const { __later } = await readGlobals(
    [
      LOADER,
      phaseLua(questieDir),
      "__later = {}",
      'local phases = QuestieLoader:ImportModule("ContentPhases")',
      "for id in pairs(phases.BlacklistForeverQuestsByPhase({}, phases.activePhases.Forever)) do __later[#__later + 1] = id end",
    ].join("\n"),
    ["__later"],
  );
  return Object.values(__later ?? {})
    .map(Number)
    .sort((a, b) => a - b);
}
