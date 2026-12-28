import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { changeLockedIndex } from "../tools/refresh/index-lock.mjs";
import {
  hasPlainFile,
  readPlainFile,
  removePlainFile,
  replacePlainFiles,
  writePlainFile,
} from "../tools/refresh/plain-files.mjs";
import { failRename } from "./fail-rename.mjs";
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

const twoFiles = (t) => {
  const root = tempDir(t, "tauracle-plain-");
  write(`${root}/a.json`, "a here");
  write(`${root}/b.json`, "b here");
  const changes = ["a", "b"].map((name) => ({
    path: `${name}.json`,
    was: Buffer.from(`${name} here`),
    now: Buffer.from(`${name} new`),
  }));
  const left = () => readdirSync(root).map((name) => `${name}: ${text(`${root}/${name}`)}`);
  return { root, changes, left };
};

test("files replaced together all change, one that was missing is made, and no part file is left", (t) => {
  const { root, changes, left } = twoFiles(t);
  replacePlainFiles(root, [...changes, { path: "c.json", was: null, now: Buffer.from("c new") }]);
  assert.deepEqual(left(), ["a.json: a new", "b.json: b new", "c.json: c new"]);
});

test("files replaced together all stay when one of them changed since it was read", (t) => {
  const { root, changes, left } = twoFiles(t);
  write(`${root}/b.json`, "b edited");
  assert.throws(() => replacePlainFiles(root, changes), /b\.json changed here meanwhile/);
  assert.deepEqual(left(), ["a.json: a here", "b.json: b edited"]);
});

for (const [name, was, meanwhile, first] of [
  ["is as it was", "a here", undefined, ["a.json: a here"]],
  ["is gone again when it was missing", null, undefined, []],
  ["keeps an edit made meanwhile", "a here", "a edited", ["a.json: a edited"]],
])
  test(`when the second of two files is not replaced, the first ${name}`, (t) => {
    const { root, changes, left } = twoFiles(t);
    if (!was) {
      rmSync(`${root}/a.json`);
      changes[0].was = null;
    }
    failRename(t, join(root, "b.json"), () => meanwhile && write(`${root}/a.json`, meanwhile));
    assert.throws(() => replacePlainFiles(root, changes), /EIO/);
    assert.deepEqual(left(), [...first, "b.json: b here"]);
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

test("a change that is not taken in is undone while the index is still locked", async (t) => {
  const index = `${tempDir(t, "tauracle-index-")}/index`;
  const lock = `${index}.lock`;
  const failedRename = () => {
    rmSync(index);
    mkdirSync(`${index}/in-the-way`, { recursive: true });
    return { code: 0 };
  };
  const cutOff = () => {
    throw new Error("cut off");
  };
  const seen = [];
  for (const change of [() => ({ code: 1 }), cutOff, failedRename]) {
    write(index, "old");
    const { code } = await changeLockedIndex(index, change, () => seen.push(existsSync(lock)));
    assert.deepEqual([code, existsSync(lock)], [1, false]);
  }
  assert.deepEqual(seen, [true, true, true]);
});

const WHEN_LOCKED = `for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$1.lock" ] && break; sleep 0.1; done
if [ -e "$1.lock" ]; then printf locked > "$1"; else printf early > "$1"; fi`;

test("the index is read only once it is locked", {
  skip: process.platform === "win32" && "no named pipes",
}, async (t) => {
  const index = `${tempDir(t, "tauracle-index-")}/index`;
  execFileSync("mkfifo", [index]);
  spawn("sh", ["-c", WHEN_LOCKED, "sh", index], { stdio: "ignore" });
  const { code } = await changeLockedIndex(index, () => ({ code: 0 }));
  assert.deepEqual([code, text(index)], [0, "locked"]);
});
