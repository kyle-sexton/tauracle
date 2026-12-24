import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { tempDir } from "./temp-dir.mjs";

test("create two fixtures", (t) => {
  for (let i = 0; i < 2; i++) {
    const dir = tempDir(t, "fixture-");
    mkdirSync(join(dir, "nested"));
    writeFileSync(join(dir, "nested", "data.json"), "{}");
  }
  t.diagnostic("both fixtures created");
  if (process.argv[2] === "fails") throw new Error("intentional failure");
});
