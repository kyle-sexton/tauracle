import {
  closeSync,
  mkdtempSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS } from "./files.mjs";

export const refusal = (why) => ({ code: 1, stdout: "", stderr: why });

const withIndex = (path) => ({ ...process.env, GIT_INDEX_FILE: path });

function fillLock(opened, index) {
  try {
    writeFileSync(opened, readFileSync(index));
  } finally {
    closeSync(opened);
  }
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
    await undo();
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
