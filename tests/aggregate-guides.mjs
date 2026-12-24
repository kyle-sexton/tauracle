import { join } from "node:path";

import { addonRoot } from "../tools/config.mjs";
import { aggregateGuides } from "../tools/route-audit.mjs";

export const AGGREGATE_INPUTS = [
  "Tauracle_Data/Zones.lua",
  "Tauracle_Data/Quests.lua",
  "Tauracle/Generated/Plan.lua",
  "Tauracle_QuestieDB/support/Forever/Zones/areaIdToUiMapId.lua",
].map((f) => join(addonRoot, f));

const read = {};

export const guidesOf = (faction) => (read[faction] ??= aggregateGuides(faction));
