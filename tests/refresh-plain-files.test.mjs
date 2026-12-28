import assert from "node:assert/strict";
import { existsSync, mkdirSync, readdirSync, readFileSync, symlinkSync } from "node:fs";
import { test } from "node:test";

import { changeLockedIndex } from "../tools/refresh/index-lock.mjs";
import {
  hasPlainFile,
  readPlainFile,
  removePlainFile,
  writePlainFile,
} from "../tools/refresh/plain-files.mjs";
import { write } from "./refresh-sandbox.mjs";
import { tempDir } from "./temp-dir.mjs";

const text = (path) => readFileSync(path, "utf8");
const linkKind = process.platform === "win32" ? "junction" : "dir";

test("a file is reached only through plain folders: a linked one is refused for every use, and what it leads to stays", (t) => {
  const base = tempDir(t, "tauracle-plain-");
  write(`${base}/private/deep/a.json`, "mine");
  mkdirSync(`${base}/root/data`, { recursive: true });
  symlinkSync(`${base}/private`, `${base}/root/data/linked`, linkKind);
  for (const path of ["data/linked/a.json", "data/linked/deep/a.json"])
    for (const use of [
      () => readPlainFile(`${base}/root`, path),
      () => hasPlainFile(`${base}/root`, path),
      () => removePlainFile(`${base}/root`, path),
      () => writePlainFile(`${base}/root`, path, Buffer.from("new")),
    ])
      assert.throws(use, /not reached through plain folders: linked is none/);
  assert.deepEqual(readdirSync(`${base}/private`), ["deep"]);
  assert.equal(text(`${base}/private/deep/a.json`), "mine");
});

test("a file under a folder that is a file is refused, a missing one reads as none, and a folder is no file", (t) => {
  const root = tempDir(t, "tauracle-plain-");
  write(`${root}/data/file`, "x");
  assert.throws(() => writePlainFile(root, "data/file/a.json", Buffer.from("y")), /file is none/);
  assert.equal(readPlainFile(root, "data/none/a.json"), null);
  assert.throws(() => removePlainFile(root, "data"), /data is no plain file/);
  assert.equal(text(`${root}/data/file`), "x");
});

test("a file is written whole into folders made for it, and no part file is left", (t) => {
  const root = tempDir(t, "tauracle-plain-");
  writePlainFile(root, "a/b/c.json", Buffer.from("one"));
  writePlainFile(root, "a/b/c.json", Buffer.from("two"));
  assert.equal(text(`${root}/a/b/c.json`), "two");
  assert.deepEqual(readdirSync(`${root}/a/b`), ["c.json"]);
  removePlainFile(root, "a/b/c.json");
  assert.deepEqual(readdirSync(`${root}/a/b`), []);
});

test("the index takes a change whole or not at all, and the lock is gone after both", async (t) => {
  const index = `${tempDir(t, "tauracle-index-")}/index`;
  write(index, "old");
  const change = (code) =>
    changeLockedIndex(index, async (env) => {
      write(env.GIT_INDEX_FILE, "new");
      if (code < 0) throw new Error("cut off");
      return { code, stdout: "", stderr: "" };
    });
  for (const [code, left] of [
    [1, "old"],
    [-1, "old"],
    [0, "new"],
  ]) {
    assert.equal((await change(code)).code, Math.abs(code));
    assert.deepEqual([text(index), existsSync(`${index}.lock`)], [left, false]);
  }
});
