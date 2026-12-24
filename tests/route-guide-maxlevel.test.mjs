import assert from "node:assert/strict";
import { test } from "node:test";

import { compileGuideText } from "../tools/route.mjs";

test("the #maxlevel header is compiled onto the guide, and a guide without it has none", () => {
  const capped = compileGuideText(
    ["#name 20-23 Capped", "#maxlevel 22", "step", "    .accept 1"].join("\n"),
  ).guide;
  assert.equal(capped.maxlevel, 22);
  const open = compileGuideText(["#name 20-23 Open", "step", "    .accept 1"].join("\n")).guide;
  assert.equal(open.maxlevel, undefined);
});
