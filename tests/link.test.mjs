import assert from "node:assert/strict";
import { existsSync, mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { checkLinks, createLinks } from "../tools/link.mjs";
import { tempDir } from "./temp-dir.mjs";

function sandbox(t) {
  const base = tempDir(t, "tauracle-link-");
  const addonRoot = join(base, "addon");
  for (const name of ["Tauracle", "Tauracle_QuestieDB"]) {
    mkdirSync(join(addonRoot, name), { recursive: true });
    writeFileSync(join(addonRoot, name, `${name}.toc`), "## Interface: 16001\n");
  }
  const wowRoot = join(base, "wow");
  const addonsDir = join(wowRoot, "Interface", "AddOns");
  mkdirSync(addonsDir, { recursive: true });
  return { base, addonRoot, wowRoot, addonsDir };
}
const statuses = (addonRoot, wowRoot) =>
  checkLinks(addonRoot, wowRoot).map((r) => `${r.name}:${r.status}`);

test("createLinks links every addon folder but the build inputs into the game AddOns folder, and checkLinks passes", (t) => {
  const { addonRoot, wowRoot, addonsDir } = sandbox(t);
  assert.deepEqual(statuses(addonRoot, wowRoot), ["Tauracle:missing"]);
  createLinks(addonRoot, wowRoot);
  assert.deepEqual(statuses(addonRoot, wowRoot), ["Tauracle:ok"]);
  assert.ok(existsSync(join(addonsDir, "Tauracle", "Tauracle.toc")));
  assert.ok(!existsSync(join(addonsDir, "Tauracle_QuestieDB")));
});

test("createLinks links the per-faction route data addons tools/route.mjs writes, beside the others", (t) => {
  const { addonRoot, wowRoot } = sandbox(t);
  for (const name of ["Tauracle_RouteHorde", "Tauracle_RouteAlliance"]) {
    mkdirSync(join(addonRoot, name));
    writeFileSync(join(addonRoot, name, `${name}.toc`), "## LoadOnDemand: 1\n");
  }
  createLinks(addonRoot, wowRoot);
  assert.deepEqual(statuses(addonRoot, wowRoot), [
    "Tauracle:ok",
    "Tauracle_RouteAlliance:ok",
    "Tauracle_RouteHorde:ok",
  ]);
});

test("createLinks refuses to replace a real folder already in the game AddOns folder", (t) => {
  const { addonRoot, wowRoot, addonsDir } = sandbox(t);
  mkdirSync(join(addonsDir, "Tauracle"));
  assert.throws(() => createLinks(addonRoot, wowRoot), /not a link to this repository/);
  assert.equal(checkLinks(addonRoot, wowRoot)[0].status, "foreign");
});

test("createLinks removes the link an earlier run made to a build input, and leaves its folder", (t) => {
  const { addonRoot, wowRoot, addonsDir } = sandbox(t);
  const dest = join(addonsDir, "Tauracle_QuestieDB");
  symlinkSync(join(addonRoot, "Tauracle_QuestieDB"), dest, "junction");
  createLinks(addonRoot, wowRoot);
  assert.ok(!existsSync(dest));
  assert.ok(existsSync(join(addonRoot, "Tauracle_QuestieDB", "Tauracle_QuestieDB.toc")));
});

test("createLinks leaves a real Tauracle_QuestieDB folder in the game AddOns folder alone", (t) => {
  const { addonRoot, wowRoot, addonsDir } = sandbox(t);
  const dest = join(addonsDir, "Tauracle_QuestieDB");
  mkdirSync(dest);
  createLinks(addonRoot, wowRoot);
  assert.ok(existsSync(dest));
});

test("createLinks leaves a build input link owned by a different checkout alone", (t) => {
  const { base, addonRoot, wowRoot, addonsDir } = sandbox(t);
  const foreign = join(
    base,
    process.platform === "win32" ? "other" : "ADDON",
    "Tauracle_QuestieDB",
  );
  mkdirSync(foreign, { recursive: true });
  const dest = join(addonsDir, "Tauracle_QuestieDB");
  symlinkSync(foreign, dest, "junction");
  createLinks(addonRoot, wowRoot);
  assert.ok(existsSync(dest));
  assert.ok(existsSync(foreign));
});
