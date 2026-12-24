import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { readWhatsTraining } from "../tools/vendor.mjs";
import { tempDir } from "./temp-dir.mjs";

const addonsDir = join(import.meta.dirname, "fixtures", "vendor", "AddOns");

test("a supersede row joins the rank groups of each class that trains or is taught one of its spells", async (t) => {
  const supersedePath = join(tempDir(t, "tauracle-vendor-supersede-"), "spell-supersede.json");
  writeFileSync(
    supersedePath,
    JSON.stringify({
      build: "test",
      rows: [
        { spellId: 774, supersededBy: 7001, source: "test" },
        { spellId: 5487, supersededBy: 7002, source: "test" },
        { spellId: 1978, supersededBy: 7003, source: "test" },
        { spellId: 6000, supersededBy: 7004, source: "test" },
      ],
    }),
  );
  const { data } = await readWhatsTraining(addonsDir, supersedePath);
  assert.deepEqual(data.overridden, {
    DRUID: [
      [1822, 1823],
      [774, 7001],
      [5487, 7002],
    ],
    HUNTER: [[1978, 7003]],
  });
});

test("without a supersede file the rank groups are WhatsTraining's alone", async (t) => {
  const { data } = await readWhatsTraining(
    addonsDir,
    join(tempDir(t, "tauracle-vendor-supersede-"), "absent.json"),
  );
  assert.deepEqual(data.overridden, { DRUID: [[1822, 1823]] });
});
