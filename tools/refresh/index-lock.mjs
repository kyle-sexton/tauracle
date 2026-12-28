import {
  closeSync,
  mkdtempSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS } from "./files.mjs";

export const refusal = (why) => ({ code: 1, stdout: "", stderr: why });

const withIndex = (path) => ({ ...process.env, GIT_INDEX_FILE: path });

function fillLock(opened, index) {
  const { atime, mtimeMs } = statSync(index);
  try {
    writeFileSync(opened, readFileSync(index));
  } finally {
    closeSync(opened);
  }
  // Invariant: no newer than the index, else git misses an edit made as the index was written.
  utimesSync(`${index}.lock`, atime, Math.floor(mtimeMs) / 1000);
}

export async function changeLockedIndex(index, change, undo = async () => {}) {
  const lock = `${index}.lock`;
  let opened;
  try {
    opened = openSync(lock, "wx");
  } catch (error) {
    return refusal(`the index is not locked: ${error.message}`);
  }
  let changed;
  try {
    fillLock(opened, index);
    changed = await change(withIndex(lock));
    if (!changed.code) retryBusy(() => renameSync(lock, index), BUSY_MS);
  } catch (error) {
    changed = refusal(`the index is not changed: ${error.message}`);
  }
  if (!changed.code) return changed;
  try {
    await undo(withIndex(lock));
    return changed;
  } finally {
    rmSync(lock, { force: true });
  }
}

export async function withScratchIndex(use) {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-index-"));
  try {
    return await use(withIndex(join(dir, "index")));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
