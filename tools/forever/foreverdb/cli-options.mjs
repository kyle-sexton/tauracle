import { join, resolve } from "node:path";
import { parseArgs } from "node:util";

import { repoRoot } from "../../config.mjs";
import { liveOptions } from "../../web.mjs";
import { readJson } from "../lib/jsonl.mjs";

export function readOptions(args) {
  const { values } = parseArgs({
    args,
    options: {
      config: { type: "string", default: join(repoRoot, "tauracle.config.json") },
      out: { type: "string" },
      type: { type: "string" },
      ids: { type: "string" },
      max: { type: "string" },
      "dry-run": { type: "boolean" },
      full: { type: "boolean" },
    },
  });
  if (values.max !== undefined && !/^\d+$/.test(values.max))
    throw new Error(
      `--max '${values.max}' is not a whole number of requests; correct it, or leave --max out for no limit`,
    );
  const config = readJson(resolve(values.config), {});
  return {
    config,
    transport: liveOptions(config).plain,
    root: values.out ? resolve(values.out) : undefined,
    type: values.type,
    ids: values.ids,
    dryRun: values["dry-run"],
    full: values.full,
    max: values.max === undefined ? undefined : Number(values.max),
  };
}
