import assert from "node:assert/strict";
import { cpSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

import { repairPrompt, researchPrompt, reviewPrompt } from "../tools/refresh/prompts.mjs";
import { fillAll } from "../tools/refresh-claude.mjs";
import { checkout, failing, OK } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";
import { tempDir } from "./temp-dir.mjs";

const root = join(import.meta.dirname, "..");
const WINDOW = {
  minutes: 60,
  startedAt: "2026-12-04T05:00:00.000Z",
  deadlineAt: "2026-12-04T06:00:00.000Z",
};
const PAGES = {
  repo: "D:/r/tauracle",
  date: "2026-12-04",
  pages: [{ url: "https://a.example/x", files: ["data/research/druid-feral.json"] }],
  cacheRoot: "D:/r/tauracle/data/web-cache",
};
const REPAIR = { what: "npm test", tests: "- a test", places: "- tests/x.test.mjs" };
const REVIEW = { what: "npm test", tests: "- a test", files: "- tools/route.mjs" };
const OPEN = /\{\{[^{}]*\}\}/;

test("every placeholder of the three prompts gets a value, the protected files among them", () => {
  for (const prompt of [
    researchPrompt({ ...PAGES, ...WINDOW }),
    repairPrompt({ ...REPAIR, ...WINDOW }),
    reviewPrompt({ ...REVIEW, ...WINDOW }),
  ])
    assert.doesNotMatch(prompt, OPEN);
  assert.ok(repairPrompt({ ...REPAIR, ...WINDOW }).includes("- `tools/refresh*`"));
});

test("a prompt with a value missing is refused by name, and braces inside a value are not a placeholder", () => {
  assert.throws(() => researchPrompt(PAGES), /no value for \{\{minutes\}\}, \{\{startedAt\}\}/);
  assert.throws(() => repairPrompt({ ...WINDOW, what: "x", tests: "y" }), /\{\{places\}\}/);
  assert.throws(() => reviewPrompt({ ...REVIEW, minutes: 20 }), /\{\{startedAt\}\}/);
  for (const [template, name] of [
    ["{{what}} {{later}}", /\{\{later\}\}/],
    ["{{what}} {{ what }}", /\{\{ what \}\}/],
    ["{{what}} {{constructor}}", /\{\{constructor\}\}/],
    ["{{what}} {{toString}}", /\{\{toString\}\}/],
  ])
    assert.throws(() => fillAll(template, { what: "x" }), name);
  const said = "✖ keeps {{unknown}}";
  assert.ok(repairPrompt({ ...REPAIR, ...WINDOW, tests: said }).includes(said));
  assert.ok(researchPrompt({ ...PAGES, ...WINDOW, failures: said }).includes(said));
});

test("a sync that brings newer prompt files in mid-run does not reach the code already loaded", async (t) => {
  const dir = tempDir(t, "tauracle-prompts-");
  cpSync(join(root, "tools"), join(dir, "tools"), { recursive: true });
  cpSync(join(root, "package.json"), join(dir, "package.json"));
  const load = (query) =>
    import(`${pathToFileURL(join(dir, "tools", "refresh", "prompts.mjs"))}${query}`);
  const loaded = await load("");
  for (const name of ["research", "repair", "review"])
    writeFileSync(join(dir, "tools", `refresh-${name}-prompt.md`), "newer {{addedLater}}\n");
  const given = { ...REPAIR, ...WINDOW };
  assert.equal(loaded.repairPrompt(given), repairPrompt(given));
  assert.equal(
    loaded.reviewPrompt({ ...REVIEW, ...WINDOW }),
    reviewPrompt({ ...REVIEW, ...WINDOW }),
  );
  assert.equal(
    loaded.researchPrompt({ ...PAGES, ...WINDOW }),
    researchPrompt({ ...PAGES, ...WINDOW }),
  );
  const newer = await load("?after-the-sync");
  assert.throws(() => newer.repairPrompt(given), /\{\{addedLater\}\}/);
});

test("a prompt file that is missing fails only the step that needs it, not the start of the runner", async (t) => {
  const dir = tempDir(t, "tauracle-prompts-");
  cpSync(join(root, "tools"), join(dir, "tools"), { recursive: true });
  cpSync(join(root, "package.json"), join(dir, "package.json"));
  rmSync(join(dir, "tools", "refresh-repair-prompt.md"));
  const loaded = await import(pathToFileURL(join(dir, "tools", "refresh", "prompts.mjs")));
  assert.throws(
    () => loaded.repairPrompt({ ...REPAIR, ...WINDOW }),
    /the repair prompt is not read: ENOENT/,
  );
  assert.doesNotMatch(loaded.reviewPrompt({ ...REVIEW, ...WINDOW }), OPEN);
});

test("the prompts the runner writes for a repair and its review have no placeholder left", async (t) => {
  const seen = [];
  const read = (lane, name) => seen.push(readFileSync(join(lane, ".work", name), "utf8"));
  let lane;
  const c = await checkout(t, {
    npm: (main) => (main ? failing("T one") : OK),
    repair: (worktree) => {
      lane = worktree;
      read(lane, "repair-prompt.md");
      write(join(lane, "tools/route.mjs"), "// v1\n");
    },
    review: () => {
      read(lane, "review-prompt.md");
    },
  });
  write(`${c.repo}/data/overrides/quests.json`, '{"1":{}}\n');
  const { log } = await c.night("2026-12-04");
  assert.equal(seen.length, 2, log);
  for (const prompt of seen) assert.doesNotMatch(prompt, OPEN);
  assert.ok(seen[0].includes("- `tools/refresh*`"));
});
