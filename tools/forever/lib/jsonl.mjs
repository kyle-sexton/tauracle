// Line-at-a-time JSONL reading and canonical JSON for the Forever store: no input file is ever read whole.
import { createHash } from "node:crypto";
import { createReadStream, existsSync, readFileSync } from "node:fs";
import { createInterface } from "node:readline";

import { byCodeUnit } from "../../order.mjs";

/** An Error with a `code`. */
export const typed = (code, message) => Object.assign(new Error(message), { code });

/** A JSON file's value, or `fallback` without the file. */
export const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : fallback;

/**
 * Each record of a JSONL file (a path or a Readable), parsed one line at a time; blank lines are skipped. `hash`, when
 * given, is a crypto Hash fed every line plus '\n', so the digest is the one hashJsonl gives for the same lines. A line
 * that does not parse throws BAD_JSONL, or goes to `onBad(line number)`, when given, and the rest are read.
 */
export async function* readJsonl(input, { hash, onBad } = {}) {
  const stream = typeof input === "string" ? createReadStream(input, { encoding: "utf8" }) : input;
  const lines = createInterface({ input: stream, crlfDelay: Number.POSITIVE_INFINITY });
  let n = 0;
  try {
    for await (const line of lines) {
      n += 1;
      hash?.update(`${line}\n`);
      if (!line.trim()) continue;
      let record;
      try {
        record = JSON.parse(line);
      } catch (error) {
        if (onBad) {
          onBad(n);
          continue;
        }
        throw typed(
          "BAD_JSONL",
          `${typeof input === "string" ? input : "stream"}:${n}: ${error.message}`,
        );
      }
      yield record;
    }
  } finally {
    lines.close();
    stream.destroy();
  }
}

/** Which lines of a file were left out, as text. */
export const badLines = (file, lines) =>
  `${file} line${lines.length > 1 ? "s" : ""} ${lines.slice(0, 3).join(", ")}${lines.length > 3 ? ` and ${lines.length - 3} more` : ""}`;

/**
 * The records of a whole JSONL file whose line `wanted` takes; none without the file. A damaged line is left out and
 * named through `log`, so the other sources read beside it still count.
 */
export function recordsIn(path, { wanted = Boolean, log = console.error } = {}) {
  const bad = [];
  const records = (existsSync(path) ? readFileSync(path, "utf8").split("\n") : []).flatMap(
    (line, i) => {
      if (!line || !wanted(line)) return [];
      try {
        return [JSON.parse(line)];
      } catch {
        bad.push(i + 1);
        return [];
      }
    },
  );
  if (bad.length) log(`could not be read: ${badLines(path, bad)}`);
  return records;
}

/** sha256 of a file's lines, each plus '\n' (line endings and a missing final newline do not change it). */
export async function hashJsonl(path) {
  const hash = createHash("sha256");
  for await (const line of createInterface({
    input: createReadStream(path, { encoding: "utf8" }),
    crlfDelay: Number.POSITIVE_INFINITY,
  }))
    hash.update(`${line}\n`);
  return hash.digest("hex");
}

/** sha256 of a whole small file's bytes, streamed. */
export async function hashFile(path) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest("hex");
}

/** The value with every object's keys sorted (arrays keep their order). */
export function sortKeys(value) {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value && typeof value === "object")
    return Object.fromEntries(
      Object.keys(value)
        .sort(byCodeUnit)
        .map((k) => [k, sortKeys(value[k])]),
    );
  return value;
}

/** One-line JSON with sorted keys: equal values give equal text. */
export const canonical = (value) => JSON.stringify(sortKeys(value));

export const sha256 = (text) => createHash("sha256").update(text).digest("hex");
