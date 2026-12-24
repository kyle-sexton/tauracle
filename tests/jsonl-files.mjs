import { readFileSync } from "node:fs";
import { join } from "node:path";

import { readJson } from "../tools/forever/lib/jsonl.mjs";
import { put } from "./redrawn-maps.mjs";

export const fixtureText = (...path) =>
  readFileSync(join(import.meta.dirname, "fixtures", ...path), "utf8").replace(/^--[^\n]*\n/, "");

export const readLines = (path) =>
  readFileSync(path, "utf8")
    .trim()
    .split("\n")
    .map((l) => JSON.parse(l));

export const writeLines = (path, rows) =>
  put(path, rows.map((r) => `${JSON.stringify(r)}\n`).join(""));

export function putSource(root, source, type, records, manifestType = {}) {
  const dir = join(root, "out", source);
  writeLines(join(dir, `${type}.jsonl`), records);
  const path = join(dir, "manifest.json");
  const manifest = readJson(path, { source, types: {} });
  manifest.types[type] = manifestType;
  put(path, JSON.stringify(manifest));
}
