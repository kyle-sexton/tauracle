import { randomBytes } from "node:crypto";
import { lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS } from "./files.mjs";

const partOf = (file) => `${file}.${randomBytes(4).toString("hex")}.part`;
const move = (from, to) => retryBusy(() => renameSync(from, to), BUSY_MS);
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

export const sameBytes = (a, b) => (a && b ? a.equals(b) : a === b);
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
  const part = partOf(file);
  try {
    writeFileSync(part, bytes, { flag: "wx" });
    move(part, file);
  } catch (error) {
    rmSync(part, { force: true });
    throw error;
  }
}

function putBack(root, { path, file, kept, now }) {
  if (!sameBytes(readPlainFile(root, path), now)) return;
  if (kept) move(kept, file);
  else removePlainFile(root, path);
}

export function replacePlainFiles(root, changes) {
  const steps = changes.map(({ path, was, now }) => {
    const { file } = plainPlace(root, path, { make: true });
    return { path, file, was, now, part: partOf(file), kept: was && partOf(file) };
  });
  const drop = (paths) => {
    for (const path of paths) if (path) rmSync(path, { force: true });
  };
  const moved = [];
  try {
    for (const { part, now, kept, was } of steps) {
      writeFileSync(part, now, { flag: "wx" });
      if (kept) writeFileSync(kept, was, { flag: "wx" });
    }
    const changed = steps.find(({ path, was }) => !sameBytes(readPlainFile(root, path), was));
    if (changed) throw new Error(`${changed.path} changed here meanwhile`);
    for (const step of steps) {
      move(step.part, step.file);
      moved.push(step);
    }
  } catch (error) {
    drop(steps.map(({ part }) => part));
    drop(steps.filter((step) => !moved.includes(step)).map(({ kept }) => kept));
    for (const step of moved) putBack(root, step);
    drop(moved.map(({ kept }) => kept));
    throw error;
  }
  drop(steps.map(({ kept }) => kept));
}
