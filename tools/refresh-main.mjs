export const DATA_LABEL = 'nightly-data';
export const REPAIR_LABEL = 'nightly-repair';
export const REVIEW_LABEL = 'needs-review';
const WORKFLOW = 'pr-require-checks.yml';
const SECOND = 1000;
const MINUTE = 60 * SECOND;
const RUN_LOOKUPS = 20;
const RUN_LOOKUP_MS = 15 * SECOND;
const CHECKS_MS = 40 * MINUTE;
const WATCH_SECONDS = '90';
const PLAIN_FILE = '100644';
const ABSENT = '000000';

const lastLine = (r) => `${r.stderr || r.stdout}`.trim().split(/\r?\n/).at(-1) ?? '';
/** What a command printed, one trimmed entry per line that is not blank. */
export const outputLines = (r) =>
  r.stdout
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

/** Creates the label, or sets the color and description of the one there. */
export const ensureLabel = (gh, name, color, description) =>
  gh(['label', 'create', name, '--color', color, '--description', description, '--force']);

/** Opens a labeled pull request: { created, url }, `url` undefined when none opened. */
async function openPull(gh, { base, branch, label, title, body }) {
  const created = await gh([
    'pr',
    'create',
    '--base',
    base,
    '--head',
    branch,
    '--label',
    label,
    '--title',
    title,
    '--body',
    body,
  ]);
  const url = outputLines(created).find((l) => l.startsWith('https://'));
  return { created, url: created.code ? undefined : url };
}

/** The files `git diff --raw -z` lists, each with the `mode` it has on the newer side. */
export function parseRaw(text) {
  const fields = text.split('\0');
  const out = [];
  for (let i = 0; i + 1 < fields.length; i += 2)
    out.push({ file: fields[i + 1], mode: fields[i].split(' ')[1] });
  return out;
}

/** The run's own open data pull requests into `base` ([{ number, branch }]): a refresh/ branch of this repository,
 *  labeled DATA_LABEL and neither REVIEW_LABEL nor REPAIR_LABEL; null when gh cannot list them. No other pull request
 *  is ever touched. */
export async function openPulls({ gh, base }) {
  const r = await gh([
    'pr',
    'list',
    '--label',
    DATA_LABEL,
    '--state',
    'open',
    '--base',
    base,
    '--json',
    'number,isCrossRepository,headRefName,labels',
    '--jq',
    `.[] | select(.isCrossRepository | not) | select(.headRefName | startswith("refresh/")) | select([.labels[].name] | (index("${REVIEW_LABEL}") or index("${REPAIR_LABEL}")) | not) | "\\(.number) \\(.headRefName)"`,
  ]);
  if (r.code) return null;
  return outputLines(r).map((l) => {
    const [number, branch] = l.split(' ');
    return { number, branch };
  });
}

/** Closes `pulls` with `comment` and deletes their branches. */
export async function closePulls({ gh, pulls, comment }) {
  for (const p of pulls)
    await gh(['pr', 'close', p.number, '--delete-branch', '--comment', comment]);
}

/** Publishes `sha`, the commit npm test passed on in this checkout, to `base` on origin without pushing `base` itself:
 *  a new branch `branch` at it, a new pull request, the checks on that very commit, then a squash merge; the
 *  run's older open pull requests are closed. Only plain JSON data files under `dataPaths` (or their deletion) are ever
 *  sent; anything else holds it all. Returns { outcome: 'current' | 'merged' | 'held', why?, url? }: 'current' when
 *  origin's `base` holds all of it already; a held pull request stays open. Nothing merges unless the checks ran on the
 *  very commit and passed. */
export async function publish({ git, gh, log, sleep, base, sha, branch, date, dataPaths }) {
  const held = (why, url) => {
    log('publish', `failed: ${why}${url ? `; ${url} stays open` : ''}`);
    return { outcome: 'held', why, url };
  };
  const upstream = `origin/${base}`;
  const fetched = await git(['fetch', 'origin', base]);
  if (fetched.code)
    return held(`${base} is not fetched (exit=${fetched.code}) ${lastLine(fetched)}`);
  const ahead = await git(['rev-list', '--count', `${upstream}..${sha}`]);
  const differs = ahead.code
    ? ahead
    : await git(['diff', '--name-only', '--no-renames', upstream, sha]);
  if (differs.code)
    return held(`${sha.slice(0, 7)} is not compared with ${upstream} (exit=${differs.code})`);
  if (Number(ahead.stdout) === 0 || !outputLines(differs).length) {
    log('publish', `${upstream} has all of ${sha.slice(0, 7)} already`);
    return { outcome: 'current' };
  }
  const raw = await git([
    'diff',
    '--raw',
    '-z',
    '--no-abbrev',
    '--no-renames',
    `${upstream}...${sha}`,
  ]);
  if (raw.code)
    return held(`${sha.slice(0, 7)} is not compared with ${upstream} (exit=${raw.code})`);
  const changed = parseRaw(raw.stdout);
  const isData = (f) => dataPaths.some((p) => f === p || f.startsWith(`${p.replace(/\/$/, '')}/`));
  const odd = changed.filter(
    (c) =>
      !isData(c.file) ||
      (c.mode !== ABSENT && (c.mode !== PLAIN_FILE || !c.file.endsWith('.json'))),
  );
  if (odd.length)
    return held(
      `${odd.map((c) => c.file).join(', ')} is no plain data file, so nothing is published`,
    );
  const files = changed.map((c) => c.file);

  const older = await openPulls({ gh, base });
  if (!older) return held('the open pull requests of the run are not listed');
  if (older.some((p) => p.branch === branch))
    return held(`${branch} has an open pull request already`);
  const pushed = await git(['push', 'origin', `${sha}:refs/heads/${branch}`]);
  if (pushed.code) return held(`git push of ${branch} exit=${pushed.code} ${lastLine(pushed)}`);
  await ensureLabel(gh, DATA_LABEL, '0E8A16', 'Data a nightly refresh run puts on main by itself');
  const { created, url } = await openPull(gh, {
    base,
    branch,
    label: DATA_LABEL,
    title: `chore(refresh): nightly refresh ${date}`,
    body: bodyOf({ files, sha, date }),
  });
  if (!url) {
    const dropped = await git(['push', 'origin', '--delete', branch]);
    return held(
      `no pull request for ${branch} (exit=${created.code}) ${lastLine(created)}; its branch on origin is deleted (exit=${dropped.code})`,
    );
  }
  log('publish', `opened ${url} with ${files.length} changed file(s)`);
  await closePulls({ gh, pulls: older, comment: `${url} holds these changes too.` });

  const why = await mergeOnPass({ gh, sleep, url, branch, sha });
  if (why) return held(why, url);
  log('publish', `merged ${url}`);
  return { outcome: 'merged', url };
}

/** Opens a pull request of the repair already pushed to `branch` at `sha`, labeled REPAIR_LABEL, and squash-merges it
 *  once the checks pass on that very commit. { url, merged: true }; { url, merged: false, why, labeled, labelCode }
 *  when it stays open for a person, labeled REVIEW_LABEL too unless gh refused (labelCode its exit); { why } when no pull
 *  request opened. */
export async function proposeRepair({ gh, log, sleep, base, branch, sha, title, body }) {
  await ensureLabel(
    gh,
    REPAIR_LABEL,
    '5319E7',
    'A nightly repair of code the run merges itself once it is judged sound and the checks pass',
  );
  const { created, url } = await openPull(gh, { base, branch, label: REPAIR_LABEL, title, body });
  if (!url)
    return { why: `no pull request for ${branch} (exit=${created.code}) ${lastLine(created)}` };
  const why = await mergeOnPass({ gh, sleep, url, branch, sha });
  if (!why) return { url, merged: true };
  const made = await ensureLabel(
    gh,
    REVIEW_LABEL,
    'FBCA04',
    'A nightly repair the run could not merge, which a person reviews and merges',
  );
  log('repair', `label create ${REVIEW_LABEL} exit=${made.code}`);
  const labeled = await gh(['pr', 'edit', url, '--add-label', REVIEW_LABEL]);
  log('repair', `pr edit --add-label ${REVIEW_LABEL} exit=${labeled.code}`);
  return { url, merged: false, why, labeled: !labeled.code, labelCode: labeled.code };
}

/** Waits for the checks of pull request `url` on `sha`, the head of `branch`, then squash-merges it at that very
 *  commit: null, or why it did not merge. */
async function mergeOnPass({ gh, sleep, url, branch, sha }) {
  const id = await checksRun({ gh, sleep, branch, sha });
  if (!id) return 'the checks did not start';
  await gh(['run', 'watch', id, '--interval', WATCH_SECONDS, '--exit-status'], {
    timeout: CHECKS_MS,
  });
  const result = await gh([
    'run',
    'view',
    id,
    '--json',
    'conclusion,headSha',
    '--jq',
    '.conclusion + " " + .headSha',
  ]);
  if (result.code || result.stdout.trim() !== `success ${sha}`) return 'the checks did not pass';
  const merged = await gh([
    'pr',
    'merge',
    url,
    '--squash',
    '--delete-branch',
    '--match-head-commit',
    sha,
  ]);
  return merged.code ? `the merge was refused (exit=${merged.code}) ${lastLine(merged)}` : null;
}

async function checksRun({ gh, sleep, branch, sha }) {
  for (let n = 0; n < RUN_LOOKUPS; n += 1) {
    await sleep(RUN_LOOKUP_MS);
    const r = await gh([
      'run',
      'list',
      '--workflow',
      WORKFLOW,
      '--branch',
      branch,
      '--commit',
      sha,
      '--event',
      'pull_request',
      '--limit',
      '1',
      '--json',
      'databaseId',
      '--jq',
      '.[].databaseId',
    ]);
    if (!r.code && outputLines(r)[0]) return outputLines(r)[0];
  }
  return null;
}

const bodyOf = ({ files, sha, date }) =>
  [
    '## Summary',
    '',
    `The data the nightly refresh of ${date} committed and tested, at commit ${sha}. It holds no code. The files it changes:`,
    '',
    ...files.map((f) => `- \`${f}\``),
    '',
    '## Evidence',
    '',
    'The full tests passed on that commit in the main checkout. The run merges this by itself once the checks pass here; otherwise it stays open and the run reports it.',
    '',
    'Refs: #31',
  ].join('\n');
