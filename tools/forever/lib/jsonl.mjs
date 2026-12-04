// Line-at-a-time JSONL reading and canonical JSON for the Forever store: no input file is ever read whole.
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { createInterface } from 'node:readline';

const typed = (code, message) => Object.assign(new Error(message), { code });

/**
 * Each record of a JSONL file (a path or a Readable), parsed one line at a time; blank lines are skipped. `hash`, when
 * given, is a crypto Hash fed every line plus '\n', so the digest is the one hashJsonl gives for the same lines.
 */
export async function* readJsonl(input, { hash } = {}) {
  const stream = typeof input === 'string' ? createReadStream(input, { encoding: 'utf8' }) : input;
  const lines = createInterface({ input: stream, crlfDelay: Infinity });
  let n = 0;
  try {
    for await (const line of lines) {
      n += 1;
      hash?.update(`${line}\n`);
      if (!line.trim()) continue;
      try {
        yield JSON.parse(line);
      } catch (error) {
        throw typed('BAD_JSONL', `${typeof input === 'string' ? input : 'stream'}:${n}: ${error.message}`);
      }
    }
  } finally {
    lines.close();
    stream.destroy();
  }
}

/** sha256 of a file's lines, each plus '\n' (line endings and a missing final newline do not change it). */
export async function hashJsonl(path) {
  const hash = createHash('sha256');
  for await (const line of createInterface({ input: createReadStream(path, { encoding: 'utf8' }), crlfDelay: Infinity })) hash.update(`${line}\n`);
  return hash.digest('hex');
}

/** sha256 of a whole small file's bytes, streamed. */
export async function hashFile(path) {
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest('hex');
}

/** The value with every object's keys sorted (arrays keep their order). */
export function sortKeys(value) {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value && typeof value === 'object') return Object.fromEntries(Object.keys(value).sort().map((k) => [k, sortKeys(value[k])]));
  return value;
}

/** One-line JSON with sorted keys: equal values give equal text. */
export const canonical = (value) => JSON.stringify(sortKeys(value));

export const sha256 = (text) => createHash('sha256').update(text).digest('hex');
