import { constants, copyFileSync, renameSync, rmSync } from "node:fs";

import { retryBusy } from "../web.mjs";
import { BUSY_MS } from "./files.mjs";

export const refusal = (why) => ({ code: 1, stdout: "", stderr: why });

export async function changeLockedIndex(index, change) {
  const lock = `${index}.lock`;
  try {
    copyFileSync(index, lock, constants.COPYFILE_EXCL);
  } catch (error) {
    return refusal(`the index is not locked: ${error.message}`);
  }
  let changed = null;
  try {
    changed = await change({ ...process.env, GIT_INDEX_FILE: lock });
    if (!changed.code) retryBusy(() => renameSync(lock, index), BUSY_MS);
    return changed;
  } catch (error) {
    changed = refusal(`the index is not changed: ${error.message}`);
    return changed;
  } finally {
    if (changed.code) rmSync(lock, { force: true });
  }
}
