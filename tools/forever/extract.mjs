import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";

import { repoRoot } from "../config.mjs";
import { printLine } from "../print.mjs";
import { foreverRoot } from "./build.mjs";
import * as clientCache from "./extract/client-cache.mjs";
import * as dungeonJournal from "./extract/dungeon-journal.mjs";
import * as ellesmere from "./extract/ellesmere.mjs";
import * as gatherlite from "./extract/gatherlite.mjs";
import * as leatrix from "./extract/leatrix.mjs";
import { writeSource } from "./extract/lib.mjs";
import * as nextstep from "./extract/nextstep.mjs";
import * as pawn from "./extract/pawn.mjs";
import * as questie from "./extract/questie.mjs";
import * as rxp from "./extract/rxp.mjs";
import * as saves from "./extract/saves.mjs";
import * as spoken from "./extract/spoken.mjs";
import * as whatstraining from "./extract/whatstraining.mjs";
import { readJson, typed } from "./lib/jsonl.mjs";

export const EXTRACTORS = Object.freeze({
  "client-cache": clientCache,
  saves,
  questie,
  rxp,
  whatstraining,
  gatherlite,
  pawn,
  nextstep,
  spoken,
  "dungeon-journal": dungeonJournal,
  leatrix,
  ellesmere,
});

export async function extractAll({
  addonsDir,
  out = foreverRoot,
  sources = Object.keys(EXTRACTORS),
  log = printLine,
} = {}) {
  const result = {};
  const failed = {};
  for (const name of sources) {
    const extractor = EXTRACTORS[name];
    if (!extractor)
      throw typed(
        "BAD_SOURCE",
        `unknown source ${name} (known: ${Object.keys(EXTRACTORS).join(", ")})`,
      );
    try {
      const { build, byType } = await extractor.extract(addonsDir, { out });
      if (!Object.values(byType).some((records) => records.length)) {
        log(`skipped source=${extractor.SOURCE} reason="not installed under ${addonsDir}"`);
        result[name] = null;
        continue;
      }
      const counts = writeSource(out, extractor.SOURCE, byType, { build });
      result[name] = counts;
      log(
        `done source=${extractor.SOURCE} build=${build ?? "-"} ${Object.entries(counts)
          .map(([t, n]) => `${t}=${n}`)
          .join(" ")}`,
      );
    } catch (error) {
      failed[extractor.SOURCE] = error.message;
      console.error(`failed source=${extractor.SOURCE} code=${error.code ?? "ERROR"}`, error);
    }
  }
  return { result, failed };
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      source: { type: "string" },
      out: { type: "string" },
      addons: { type: "string" },
      config: { type: "string" },
    },
  });
  const configPath = resolve(values.config ?? join(repoRoot, "tauracle.config.json"));
  const config = readJson(configPath, {});
  const addonsDir =
    values.addons ?? (config.wowRoot ? join(config.wowRoot, "Interface", "AddOns") : null);
  if (!addonsDir || !existsSync(addonsDir)) {
    console.error(
      `failed code=NO_ADDONS no AddOns folder: pass --addons or set wowRoot in ${configPath}`,
    );
    process.exitCode = 1;
  } else {
    const { failed } = await extractAll({
      addonsDir,
      out: values.out ? resolve(values.out) : undefined,
      sources: values.source?.split(","),
    });
    if (Object.keys(failed).length) process.exitCode = 1;
  }
}
