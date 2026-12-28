import { randomBytes } from "node:crypto";
import { lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS } from "./files.mjs";

const at = (path) => lstatSync(path, { throwIfNoEntry: false });

function plainFolder(root, path, { make = false } = {}) {
  const folders = dirname(path).split("/");
  let folder = root;
  for (const name of folders.filter((f) => f !== ".")) {
    folder = join(folder, name);
    const found = at(folder);
    if (found && !found.isDirectory())
      throw new Error(`${path} is not reached through plain folders: ${name} is none`);
    if (found) continue;
    if (!make) return null;
    mkdirSync(folder);
  }
  return folder;
}

function plainPlace(root, path, options) {
  const folder = plainFolder(root, path, options);
  if (!folder) return null;
  const file = join(folder, basename(path));
  const found = at(file);
  if (found && !found.isFile()) throw new Error(`${path} is no plain file`);
  return { file, exists: Boolean(found) };
}

export const hasPlainFile = (root, path) => Boolean(plainPlace(root, path)?.exists);

export function readPlainFile(root, path) {
  const place = plainPlace(root, path);
  return place?.exists ? readFileSync(place.file) : null;
}

export function removePlainFile(root, path) {
  const place = plainPlace(root, path);
  if (place?.exists) retryBusy(() => rmSync(place.file), BUSY_MS);
}

export function writePlainFile(root, path, bytes) {
  const { file } = plainPlace(root, path, { make: true });
  const part = `${file}.${randomBytes(4).toString("hex")}.part`;
  try {
    writeFileSync(part, bytes, { flag: "wx" });
    retryBusy(() => renameSync(part, file), BUSY_MS);
  } catch (error) {
    rmSync(part, { force: true });
    throw error;
  }
}
