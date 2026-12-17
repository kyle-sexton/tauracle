/** The committed data a nightly run writes that stands on its own on main. */
export const DATA_PATHS = ['data/research', 'data/overrides', 'data/spell-supersede.json'];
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
const under = (paths) => (file) => paths.some((p) => file === p || file.startsWith(`${p}/`));

/** Puts the data on origin/`workBranch` that origin/main lacks onto main: a branch from main holding only those files, a
 *  pull request, the online tests, then a squash merge. The route audit's known holds (`holdsDir`) go along only while
 *  `workBranch` has no unmerged code, since they belong to the code that judged them. An older data pull request still open
 *  is closed for the new one, which holds its changes too. Returns { outcome: 'current' | 'merged' | 'held', why?, url? };
 *  nothing merges unless the tests ran on the very commit and passed. */
export async function landData({ git, gitIn, gh, log, openLane, prepare, dropLane, sleep, workBranch, holdsDir, date, trailers }) {
  const held = (why, url) => { log('main', `failed: ${why}${url ? `; ${url} stays open` : ''}`); return { outcome: 'held', why, url }; };
  const source = `origin/${workBranch}`;
  const fetched = await git(['fetch', 'origin', 'main', workBranch]);
  if (fetched.code) return held(`main is not fetched (exit=${fetched.code})`);
  const compared = await git(['diff', '--name-only', '--no-renames', 'origin/main', source]);
  if (compared.code) return held(`${source} is not compared with main (exit=${compared.code})`);
  const changed = lines(compared);
  const standsAlone = changed.every(under([...DATA_PATHS, holdsDir]));
  const files = changed.filter(under(standsAlone ? [...DATA_PATHS, holdsDir] : DATA_PATHS));
  if (!files.length) { log('main', 'has the newest data'); return { outcome: 'current' }; }

  const lane = await openLane('-main', 'origin/main');
  if (lane.code) return held(`no worktree for ${lane.branch} (exit=${lane.code})`);
  let sha;
  try {
    prepare(lane.worktree);
    for (const args of [
      ['restore', `--source=${source}`, '--staged', '--worktree', '--', ...files],
      ['commit', '-m', `chore(data): nightly data ${date}`, '-m', trailers],
      ['push', '--set-upstream', 'origin', lane.branch],
    ]) {
      const r = await gitIn(lane.worktree, args);
      if (r.code) return held(`git ${args[0]} of the data branch exit=${r.code} ${lastLine(r)}`);
    }
    sha = (await gitIn(lane.worktree, ['rev-parse', 'HEAD'])).stdout.trim();
  } finally {
    await dropLane(lane);
  }

  const older = await gh(['pr', 'list', '--label', DATA_LABEL, '--state', 'open', '--base', 'main', '--json', 'number,isCrossRepository', '--jq', '.[] | select(.isCrossRepository | not) | .number']);
  if (older.code) return held(`the open data pull requests are not listed (exit=${older.code})`);
  await gh(['label', 'create', DATA_LABEL, '--color', '0E8A16', '--description', 'Data a nightly refresh run puts on main by itself', '--force']);
  const created = await gh(['pr', 'create', '--base', 'main', '--head', lane.branch, '--label', DATA_LABEL, '--title', `chore(data): nightly data ${date}`, '--body', bodyOf({ files, workBranch, date })]);
  const url = lines(created).find((l) => l.startsWith('https://'));
  if (created.code || !url) return held(`no pull request for ${lane.branch} (exit=${created.code}) ${lastLine(created)}`);
  log('main', `opened ${url} with ${files.length} data file(s)`);
  for (const number of lines(older)) await gh(['pr', 'close', number, '--delete-branch', '--comment', `${url} holds these changes too.`]);

  const id = await testRun({ gh, sleep, branch: lane.branch, sha });
  if (!id) return held('the online tests did not start', url);
  const watched = await gh(['run', 'watch', id, '--interval', WATCH_SECONDS, '--exit-status'], { timeout: CHECKS_MS });
  const result = await gh(['run', 'view', id, '--json', 'conclusion,headSha', '--jq', '.conclusion + " " + .headSha']);
  if (watched.code || result.code || result.stdout.trim() !== `success ${sha}`) return held('the online tests did not pass', url);
  const merged = await gh(['pr', 'merge', url, '--squash', '--delete-branch', '--match-head-commit', sha]);
  if (merged.code) return held(`the merge was refused (exit=${merged.code}) ${lastLine(merged)}`, url);
  log('main', `merged ${url}`);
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

const bodyOf = ({ files, workBranch, date }) => [
  '## Summary',
  '',
  `The data the nightly refresh of ${date} wrote, taken from \`${workBranch}\`. It holds no code.`,
  '',
  ...files.map((f) => `- \`${f}\``),
  '',
  '## Evidence',
  '',
  `The full tests passed with this data on \`${workBranch}\` before it was pushed there. The run merges this by itself once the online tests pass on this commit; otherwise it stays open and the run reports it.`,
  '',
  'Refs #31',
].join('\n');
