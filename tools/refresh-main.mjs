export const DATA_LABEL = 'nightly-data';
const WORKFLOW = 'test';
const SECOND = 1000;
const MINUTE = 60 * SECOND;
const RUN_LOOKUPS = 20;
const RUN_LOOKUP_MS = 15 * SECOND;
const CHECKS_MS = 40 * MINUTE;
const WATCH_SECONDS = '90';

const lastLine = (r) => `${r.stderr || r.stdout}`.trim().split(/\r?\n/).at(-1) ?? '';
const lines = (r) => r.stdout.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);

/** Publishes `sha`, the commit npm test passed on in this checkout, to `base` on origin without pushing `base` itself: a
 *  new branch `branch` at it, a pull request, the online tests on that very commit, then a squash merge. Older open
 *  pull requests of the run are closed. Returns { outcome: 'current' | 'merged' | 'held', why?, url? }: 'current' when
 *  origin's `base` holds all of it already; a held pull request stays open. Nothing merges unless the tests ran on the
 *  very commit and passed. */
export async function publish({ git, gh, log, sleep, base, sha, branch, date }) {
  const held = (why, url) => { log('publish', `failed: ${why}${url ? `; ${url} stays open` : ''}`); return { outcome: 'held', why, url }; };
  const upstream = `origin/${base}`;
  const fetched = await git(['fetch', 'origin', base]);
  if (fetched.code) return held(`${base} is not fetched (exit=${fetched.code}) ${lastLine(fetched)}`);
  const ahead = await git(['rev-list', '--count', `${upstream}..${sha}`]);
  const diff = ahead.code ? ahead : await git(['diff', '--name-only', '--no-renames', upstream, sha]);
  if (diff.code) return held(`${sha.slice(0, 7)} is not compared with ${upstream} (exit=${diff.code})`);
  const files = lines(diff);
  if (Number(ahead.stdout) === 0 || !files.length) {
    log('publish', `${upstream} has all of ${sha.slice(0, 7)} already`);
    return { outcome: 'current' };
  }

  const pushed = await git(['push', 'origin', `${sha}:refs/heads/${branch}`]);
  if (pushed.code) return held(`git push of ${branch} exit=${pushed.code} ${lastLine(pushed)}`);
  const older = await gh(['pr', 'list', '--label', DATA_LABEL, '--state', 'open', '--base', base, '--json', 'number,isCrossRepository', '--jq', '.[] | select(.isCrossRepository | not) | .number']);
  await gh(['label', 'create', DATA_LABEL, '--color', '0E8A16', '--description', 'Commits a nightly refresh run puts on main by itself', '--force']);
  const created = await gh(['pr', 'create', '--base', base, '--head', branch, '--label', DATA_LABEL, '--title', `chore(refresh): nightly refresh ${date}`, '--body', bodyOf({ files, sha, date })]);
  const url = lines(created).find((l) => l.startsWith('https://'));
  if (created.code || !url) {
    const dropped = await git(['push', 'origin', '--delete', branch]);
    return held(`no pull request for ${branch} (exit=${created.code}) ${lastLine(created)}; its branch on origin is deleted (exit=${dropped.code})`);
  }
  log('publish', `opened ${url} with ${files.length} changed file(s)`);
  if (!older.code) for (const number of lines(older)) await gh(['pr', 'close', number, '--delete-branch', '--comment', `${url} holds these changes too.`]);

  const id = await testRun({ gh, sleep, branch, sha });
  if (!id) return held('the online tests did not start', url);
  await gh(['run', 'watch', id, '--interval', WATCH_SECONDS, '--exit-status'], { timeout: CHECKS_MS });
  const result = await gh(['run', 'view', id, '--json', 'conclusion,headSha', '--jq', '.conclusion + " " + .headSha']);
  if (result.code || result.stdout.trim() !== `success ${sha}`) return held('the online tests did not pass', url);
  const merged = await gh(['pr', 'merge', url, '--squash', '--delete-branch', '--match-head-commit', sha]);
  if (merged.code) return held(`the merge was refused (exit=${merged.code}) ${lastLine(merged)}`, url);
  log('publish', `merged ${url}`);
  return { outcome: 'merged', url };
}

async function testRun({ gh, sleep, branch, sha }) {
  for (let n = 0; n < RUN_LOOKUPS; n += 1) {
    await sleep(RUN_LOOKUP_MS);
    const r = await gh(['run', 'list', '--workflow', WORKFLOW, '--branch', branch, '--commit', sha, '--event', 'pull_request', '--limit', '1', '--json', 'databaseId', '--jq', '.[].databaseId']);
    if (!r.code && lines(r)[0]) return lines(r)[0];
  }
  return null;
}

const bodyOf = ({ files, sha, date }) => [
  '## Summary',
  '',
  `What the nightly refresh of ${date} committed and tested, at commit ${sha}. The files it changes:`,
  '',
  ...files.map((f) => `- \`${f}\``),
  '',
  '## Evidence',
  '',
  'The full tests passed on that commit in the main checkout. The run merges this by itself once the online tests pass here; otherwise it stays open and the run reports it.',
  '',
  'Refs #31',
].join('\n');
