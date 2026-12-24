// A guide's own `#maxlevel` header (RXPGuides IsGuideActive LevelCheck) is compiled onto the guide; a guide without one
// has none, so only the header ever drops a guide by level (D43).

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
