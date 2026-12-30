import { readFileSync } from "node:fs";
import { join } from "node:path";

import { tocMetadata } from "./forever/extract/lib.mjs";

export const TOC = "QuestieDB_Forever.toc";

export const questieVersion = (addonsDir) =>
  tocMetadata(readFileSync(join(addonsDir, "QuestieDB", TOC), "utf8")).get("Version") ?? null;

export const TAURACLE_FILES = ["Core/Boot.lua", "Core/ClientApi/Base.lua"];
export const SOURCE_FILES = [
  "Sources/Quests/Port.lua",
  "Sources/QuestieDB/Adapter.lua",
  "Sources/TauracleData/Adapter.lua",
  "Features/Quests/Dump.lua",
];
