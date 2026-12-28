import { randomBytes } from "node:crypto";
import { lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS, remove } from "./files.mjs";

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

function assertUnchanged(root, { path, was }) {
  if (!sameBytes(readPlainFile(root, path), was)) throw new Error(`${path} changed here meanwhile`);
}

const replace = (root, step) =>
  retryBusy(() => {
    assertUnchanged(root, step);
    renameSync(step.part, step.file);
  }, BUSY_MS);

const putBack = (root, { path, file, kept, now }) =>
  retryBusy(() => {
    if (!sameBytes(readPlainFile(root, path), now)) return;
    if (kept) renameSync(kept, file);
    else rmSync(file);
  }, BUSY_MS);

function errorOf(action) {
  try {
    action();
    return null;
  } catch (error) {
    return error;
  }
}

const dropParts = (steps) => {
  for (const { part, kept } of steps)
    for (const path of [part, kept]) if (path) errorOf(() => remove(path));
};

const whyStuck = ({ path, kept, error }) =>
  `${path} is not put back (${error.message}); ${kept ? `what it held is in ${basename(kept)}` : "it was missing before"}`;

export function replacePlainFiles(root, changes) {
  const steps = changes.map(({ path, was, now }) => {
    const { file } = plainPlace(root, path, { make: true });
    return { path, file, was, now, part: partOf(file), kept: was && partOf(file) };
  });
  const moved = [];
  try {
    for (const { part, now, kept, was } of steps) {
      writeFileSync(part, now, { flag: "wx" });
      if (kept) writeFileSync(kept, was, { flag: "wx" });
    }
    for (const step of steps) assertUnchanged(root, step);
    for (const step of steps) {
      replace(root, step);
      moved.push(step);
    }
  } catch (cause) {
    const stuck = moved
      .map((step) => ({ ...step, error: errorOf(() => putBack(root, step)) }))
      .filter(({ error }) => error);
    dropParts(steps.filter(({ path }) => !stuck.some((step) => step.path === path)));
    if (!stuck.length) throw cause;
    throw new Error([cause.message, ...stuck.map(whyStuck)].join("; "), { cause });
  }
  dropParts(steps);
}
