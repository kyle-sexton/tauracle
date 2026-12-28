import { basename } from "node:path";

import { mergeHolds } from "../route-audit.mjs";

const LIST = ".known.json";
const ABSENT_IN_HEAD = /^[?A]/;
const knownIn = (text) => JSON.parse(text).known;

export async function holdsSinceHead({ changes, fileInHead, fileHere }) {
  const [added, removed] = [[], []];
  for (const { state, path } of changes.filter((c) => c.path.endsWith(LIST))) {
    const before = ABSENT_IN_HEAD.test(state) ? [] : knownIn(await fileInHead(path));
    const here = fileHere(path);
    const since = mergeHolds(before, new Set(here ? knownIn(here.toString()) : []));
    const named = (key) => `${basename(path, LIST)} ${key}`;
    added.push(...since.added.map(named));
    removed.push(...since.removed.map(named));
  }
  return { added, removed };
}
