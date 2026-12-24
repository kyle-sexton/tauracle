import { readFileSync } from "node:fs";
import { join } from "node:path";

import { areaMap } from "../tools/consensus.mjs";
import { fixtureText } from "./jsonl-files.mjs";

const dir = join(import.meta.dirname, "fixtures", "consensus");
export const fixture = (name) => fixtureText("consensus", name);
export const questieRows = JSON.parse(
  readFileSync(join(dir, "questie-quests.json"), "utf8"),
).quests;
export const areas = areaMap(fixture("questie-zones.lua"));
export const WH = "https://www.wowhead.com/forever";

export const PAGES = {
  "https://nether.wowhead.com/forever/tooltip/quest/30": "wowhead-tooltip-30.txt",
  "https://nether.wowhead.com/forever/tooltip/quest/33": "wowhead-tooltip-33.txt",
  [`${WH}/quest=30`]: "wowhead-quest-30.html",
  [`${WH}/quest=33`]: "wowhead-quest-33.html",
  [`${WH}/item=15882`]: "wowhead-item-15882.html",
  [`${WH}/item=750`]: "wowhead-item-750.html",
  [`${WH}/object=177844`]: "wowhead-object-177844.html",
};

export const candidate = (source, value, extra = {}) => ({
  value,
  url: `https://src/${source}`,
  checkedAt: "t",
  ...extra,
});
