import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { tempDir } from "./temp-dir.mjs";

export function webOptions(t, prefix, overrides) {
  const dir = tempDir(t, prefix);
  return {
    cacheRoot: join(dir, "cache"),
    rawCacheRoot: join(dir, "raw"),
    ledgerPath: join(dir, "refresh.json"),
    remainingCredits: async () => 491,
    budget: "daily",
    ...overrides,
  };
}

export const ledger = (opts) =>
  existsSync(opts.ledgerPath) ? JSON.parse(readFileSync(opts.ledgerPath, "utf8")).web : {};

export const forbidden = { plain: async () => ({ status: 403, text: "" }) };
