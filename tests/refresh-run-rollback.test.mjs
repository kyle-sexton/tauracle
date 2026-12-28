import assert from "node:assert/strict";
import { existsSync, readFileSync, rmSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { test } from "node:test";

import { readLedger } from "../tools/refresh.mjs";
import {
  checkout,
  failing,
  GUIDE,
  held,
  KNOWN,
  knownList,
  OK,
  person,
  RESEARCH,
} from "./refresh-git-sandbox.mjs";
import { before } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const KNOWN_DIR = dirname(KNOWN);
const ALLIANCE = KNOWN.replace("Horde", "Alliance");
const [GONE, NOTES, ADDED] = ["gone", "notes", "added"].map((n) => `${KNOWN_DIR}/${n}.json`);
const [STAGED, HERE] = [knownList(held(1)), knownList(held(2))];
const UNDER_NEWER = /main still has the refused merge \w{7} under newer commits/;

const read = (c, path) =>
  existsSync(`${c.repo}/${path}`) ? readFileSync(`${c.repo}/${path}`, "utf8") : "gone";
const pushed = (c) =>
  c.calls.flatMap((s) => s.match(/^git push origin ([0-9a-f]{40}):refs\/heads\//)?.[1] ?? []);
const override = (name) => `data/overrides/${name}.json`;
const commit = async (c, name) => {
  write(`${c.repo}/${override(name)}`, "{}\n");
  await c.git("add", override(name));
  await c.git("commit", "-qm", name);
  return c.head();
};
const newResearch = () => ({
  pages: [{ url: "https://a.example/x", files: [RESEARCH], via: "plain", changed: true }],
  research: (live) => {
    write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: "2026-12-04" });
    return `changed=${basename(RESEARCH)}`;
  },
});

test("a refused merge goes out and leaves what is staged or edited in the known lists as it was", async (t) => {
  const does = { ...newResearch(), npm: (main) => (main ? failing("T one") : OK) };
  const files = Object.fromEntries([ALLIANCE, GONE, NOTES].map((f) => [f, knownList([])]));
  const c = await checkout(t, does, { files });
  const good = await c.head();
  for (const path of [KNOWN, ALLIANCE, ADDED]) write(`${c.repo}/${path}`, STAGED);
  rmSync(`${c.repo}/${GONE}`);
  await c.git("add", "--", KNOWN_DIR);
  for (const path of [KNOWN, NOTES]) write(`${c.repo}/${path}`, HERE);
  const here = async () => [
    await c.git("status", "--porcelain", "--", KNOWN_DIR),
    await c.git("ls-files", "--stage", "--", KNOWN_DIR),
    ...[KNOWN, ALLIANCE, ADDED, NOTES].map((path) => read(c, path)),
  ];
  const mine = await here();
  const { said, log } = await c.night("2026-12-04");
  assert.ok(said(/ merge failed: tests fail after the merge; reset --keep \w+ exit=0; /), log);
  assert.equal(await c.head(), good);
  assert.deepEqual(await here(), mine, log);
});

test("a refused merge that changed a known list edited here since stays in with the edit, and the run stops", async (t) => {
  const c = await checkout(t, {});
  const back = await c.head();
  write(`${c.repo}/${KNOWN}`, STAGED);
  await c.git("commit", "-qam", "refused");
  const at = await c.head();
  write(c.ctx.ledgerPath, { refused: { at, back } });
  write(`${c.repo}/${KNOWN}`, HERE);
  const { code, issue, log } = await c.night("2026-12-04");
  assert.deepEqual([await c.head(), read(c, KNOWN)], [at, HERE], log);
  assert.equal(code, 1);
  assert.match(issue, /still has a merge the run refused/);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
});

test("a commit made here while the merged research is tested is published only once it is tested too", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const tested = [];
  let mine;
  does.npm = async (main) => {
    if (!main) return OK;
    tested.push(await c.head());
    mine ??= await commit(c, "mine");
    return OK;
  };
  const { log } = await c.night("2026-12-04");
  assert.deepEqual(pushed(c), [mine], log);
  assert.ok(tested.includes(mine), "npm test ran on the published commit");
});

test("a commit made here while unpublished commits are tested stays here, and only the tested commit is published", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  await commit(c, "unpushed");
  write(c.ctx.ledgerPath, { pendingPush: true });
  const tested = [];
  const names = ["during the test of the build", "during the test before the publish"];
  does.npm = async () => {
    tested.push(await c.head());
    if (names.length) await commit(c, names.shift());
    return OK;
  };
  const { log } = await c.night("2026-12-04");
  assert.equal(tested.length, 2, log);
  assert.deepEqual(pushed(c), [tested[1]], log);
  const last = override("during the test before the publish");
  await assert.rejects(c.onMain(last), "the untested commit is not on origin");
  assert.equal(await c.git("show", `HEAD:${last}`), "{}", "it stays here");
});

test("a commit made here while merged research fails its tests is not taken out with the merge", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const back = await c.head();
  let at;
  let mine;
  does.npm = async (main) => {
    if (!main) return OK;
    at ??= await c.head();
    mine ??= await commit(c, "mine");
    return failing("T one");
  };
  const { issue, log } = await c.night("2026-12-04");
  assert.equal(await c.head(), mine, log);
  assert.match(issue, UNDER_NEWER);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
  const second = await c.night("2026-12-05");
  assert.equal(await c.head(), mine, second.log);
});

test("a commit made here while origin's new commits fail their tests is not taken out with them", async (t) => {
  const does = { createFails: true };
  const c = await checkout(t, does);
  const back = await commit(c, "unpushed");
  write(c.ctx.ledgerPath, { pendingPush: true, tested: back });
  before(does, "push origin --delete", () => person(c, { "tools/person.mjs": "//\n" }));
  let at;
  let mine;
  does.npm = async () => {
    at ??= await c.head();
    mine ??= await commit(c, "mine");
    return failing("T one");
  };
  const { issue, log } = await c.night("2026-12-04");
  assert.equal(await c.head(), mine, log);
  assert.match(issue, UNDER_NEWER);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
});
