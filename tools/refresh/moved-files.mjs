import { createHash } from "node:crypto";
import {
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  renameSync,
  rmdirSync,
  rmSync,
} from "node:fs";
import { dirname, join } from "node:path";

import { retryBusy } from "../web.mjs";
import { BUSY_MS, remove } from "./files.mjs";
import { listed, STATUS_OF_EACH_FILE, statusPaths } from "./git-paths.mjs";

const ABSENT = "absent";
const FOLDER = "folder";
const PATHS_PER_COMMAND = 100;
const OWNER_MAY_RUN = 0o100;

function stateAt(file) {
  const found = lstatSync(file, { throwIfNoEntry: false });
  if (!found) return ABSENT;
  if (found.isSymbolicLink()) return `link ${readlinkSync(file)}`;
  if (!found.isFile()) return FOLDER;
  const kind = found.mode & OWNER_MAY_RUN ? "program" : "file";
  return `${kind} ${createHash("sha256").update(readFileSync(file)).digest("hex")}`;
}
const isNoFile = (state) => state === ABSENT || state === FOLDER;

function removeEmptyFolders(repo, path) {
  for (let folder = dirname(path); folder !== "."; folder = dirname(folder))
    try {
      rmdirSync(join(repo, folder));
    } catch {
      return;
    }
}

function changesIn(raw) {
  const fields = listed(raw);
  const changes = [];
  for (let i = 0; i + 1 < fields.length; i += 2) {
    const [, , was, now, state] = fields[i].split(" ");
    changes.push({ path: fields[i + 1], was, now, isRemoved: state === "D" });
  }
  return changes;
}

const gitOrThrow = async (git, args, env) => {
  const r = await git(args, env);
  if (r.code) throw new Error(`git ${args[0]} exit=${r.code} ${r.stderr}`.trim());
  return r;
};

export async function filesToMove({ repo, git, from, to, env }) {
  const flags = ["--raw", "-z", "--no-abbrev", "--no-renames"];
  const changes = changesIn(await gitOrThrow(git, ["diff", ...flags, from, to, "--"]));
  const dirtyNow = async () =>
    new Set(statusPaths(await gitOrThrow(git, STATUS_OF_EACH_FILE, env)));
  const dirty = await dirtyNow();
  const stateOf = ({ path }) => stateAt(join(repo, path));
  const before = new Map(changes.map((change) => [change.path, stateOf(change)]));
  const hadNoFile = ({ path }) => isNoFile(before.get(path));

  const inBatches = async (paths, ...command) => {
    let stdout = "";
    for (let i = 0; i < paths.length; i += PATHS_PER_COMMAND) {
      const batch = paths.slice(i, i + PATHS_PER_COMMAND);
      stdout += (await gitOrThrow(git, [...command, "--", ...batch])).stdout;
    }
    return stdout;
  };
  const blobsOf = async (some) => {
    const paths = some.filter((c) => /^(file|program) /.test(stateOf(c))).map((c) => c.path);
    const blobs = (await inBatches(paths, "hash-object")).split(/\r?\n/);
    return new Map(paths.map((path, i) => [path, blobs[i]]));
  };
  const changedOf = (some) => some.filter((c) => stateOf(c) !== before.get(c.path));

  // Invariant: a file that is neither missing nor the moved one is an edit made here; it stays.
  const leftByGit = async (some) => {
    const changed = changedOf(some).map((c) => ({ ...c, seen: stateOf(c) }));
    const blobs = await blobsOf(changed);
    return changed.filter((c) => c.seen === ABSENT || blobs.get(c.path) === c.now);
  };
  // Invariant: the file is looked at again right before it goes; one edited since it was seen stays.
  const ifAsSeen = (change, act) =>
    retryBusy(() => {
      if (stateOf(change) === change.seen) act(join(repo, change.path));
    }, BUSY_MS);
  const putBack = async (lost) => {
    if (!lost.length) return;
    const gitDir = (await gitOrThrow(git, ["rev-parse", "--absolute-git-dir"])).stdout.trim();
    const copies = mkdtempSync(`${gitDir}/tauracle-restore-`);
    try {
      const paths = lost.map((c) => c.path);
      await inBatches(paths, "checkout-index", `--prefix=${copies}/`);
      for (const change of lost)
        ifAsSeen(change, (file) => {
          mkdirSync(dirname(file), { recursive: true });
          renameSync(join(copies, change.path), file);
        });
    } finally {
      remove(copies);
    }
  };
  const isRestored = async () => {
    const changed = changedOf(changes);
    const blobs = await blobsOf(changed);
    return changed.every((c) => !dirty.has(c.path) && blobs.get(c.path) === c.was);
  };

  return {
    areMoved: async () => {
      const left = await dirtyNow();
      return changes.every(
        (c) => dirty.has(c.path) || !(left.has(c.path) || (c.isRemoved && !isNoFile(stateOf(c)))),
      );
    },
    restore: async () => {
      for (const change of await leftByGit(changes.filter(hadNoFile))) {
        ifAsSeen(change, (file) => rmSync(file, { force: true }));
        removeEmptyFolders(repo, change.path);
      }
      await putBack(await leftByGit(changes.filter((c) => !hadNoFile(c))));
      return isRestored();
    },
  };
}

export async function isMovedInPart({ repo, git, from, to }) {
  const changed = await git(["diff", "--name-only", "-z", "--no-renames", from, to]);
  const status = await git(STATUS_OF_EACH_FILE);
  const files = await git(["ls-files", "-z"]);
  if (changed.code || status.code || files.code) return true;
  const dirty = new Set(statusPaths(status));
  const tracked = new Set(listed(files));
  const isLeftover = (path) => !tracked.has(path) && !isNoFile(stateAt(join(repo, path)));
  return listed(changed).some((path) => dirty.has(path) || isLeftover(path));
}
