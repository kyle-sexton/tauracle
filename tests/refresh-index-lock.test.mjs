import assert from "node:assert/strict";
import { existsSync, readdirSync, readlinkSync, rmSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { changeLockedIndex } from "../tools/refresh/index-lock.mjs";
import { write } from "./refresh-sandbox.mjs";
import { skipIf } from "./skip-if.mjs";
import { tempDir } from "./temp-dir.mjs";

const OPEN_FILES = "/proc/self/fd";
const openFiles = () =>
  readdirSync(OPEN_FILES).flatMap((fd) => {
    try {
      return [readlinkSync(join(OPEN_FILES, fd))];
    } catch {
      return [];
    }
  });

test(
  "an index that cannot be read leaves no lock, and no open file of it",
  skipIf(process.platform !== "linux" && "only Linux lists the open files"),
  async (t) => {
    const index = join(tempDir(t, "tauracle-lock-"), "index");
    write(index, "");
    rmSync(index);
    let isChanged = false;
    const r = await changeLockedIndex(index, () => {
      isChanged = true;
    });
    assert.match(r.stderr, /the index is not changed: ENOENT/);
    assert.deepEqual([r.code, isChanged, existsSync(`${index}.lock`)], [1, false, false]);
    assert.deepEqual(
      openFiles().filter((path) => path.startsWith(`${index}.lock`)),
      [],
    );
  },
);
