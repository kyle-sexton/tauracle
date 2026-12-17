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
const PLAIN_FILE = '100644';
const ABSENT = '000000';

const lastLine = (r) => `${r.stderr || r.stdout}`.trim().split(/\r?\n/).at(-1) ?? '';
const lines = (r) => r.stdout.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
const under = (paths) => (file) => paths.some((p) => file === p || file.startsWith(`${p}/`));

/** The files `git diff --raw -z` lists, each with the `mode` it has on the newer side. */
export function parseRaw(text) {
  const fields = text.split('\0');
  const out = [];
  for (let i = 0; i + 1 < fields.length; i += 2) {
    out.push({ file: fields[i + 1], mode: fields[i].split(' ')[1] });
  }
  return out;
}

/** Puts the data of the pushed commit this run tested (`tested()`) that origin/main lacks onto main: a branch from main
 *  holding only those files, a pull request, the online tests, then a squash merge. Main has to be part of that
 *  commit's history first (`takeMain`), so that whatever differs is newer there and nothing main got another way is
 *  undone. Left out are the files an unmerged commit changed together with code, and the route audit's known holds
 *  (`holdsDir`) while any code is unmerged, since they belong to that code.
 *  Returns { outcome: 'skipped' | 'current' | 'merged' | 'held', why?, url?, own? }; nothing merges unless the tests ran on the
 *  very commit and passed. */
export async function landData({ git, gitIn, gh, log, openLane, prepare, dropLane, dropRemote, sleep, takeMain, workBranch, tested, holdsDir, date, trailers }) {
  const held = (why, url) => { log('main', `failed: ${why}${url ? `; ${url} stays open` : ''}`); return { outcome: 'held', why, url }; };
  const isData = under([...DATA_PATHS, holdsDir]);
  const apart = await takeMain();
  if (apart?.own) return { ...held(apart.why), own: true };
  if (apart) { log('main', `waits: ${apart.why}`); return { outcome: 'skipped' }; }
  const source = tested();
  if (!source || (await git(['merge-base', '--is-ancestor', source, `origin/${workBranch}`])).code) {
    log('main', `skipped: no tested commit is on origin/${workBranch}`);
    return { outcome: 'skipped' };
  }
  const compared = await git(['diff', '--raw', '-z', '--no-abbrev', '--no-renames', 'origin/main', source]);
  if (compared.code) return held(`the tested commit is not compared with main (exit=${compared.code})`);
  if ((await git(['merge-base', '--is-ancestor', 'origin/main', source])).code) {
    log('main', 'waits: the last tested commit does not hold all of main yet');
    return { outcome: 'skipped' };
  }
  const changed = parseRaw(compared.stdout);
  const codeWaits = changed.some((c) => !isData(c.file));
  const withCode = codeWaits ? await changedWithCode({ git, source, isData }) : new Set();
  const wanted = changed.filter((c) => under(codeWaits ? DATA_PATHS : [...DATA_PATHS, holdsDir])(c.file) && !withCode.has(c.file));
  for (const file of withCode) log('main', `${file} waits for the code it changed with`);
  const odd = wanted.filter((c) => !c.file.endsWith('.json') || ![PLAIN_FILE, ABSENT].includes(c.mode));
  if (odd.length) return held(`${odd.map((c) => c.file).join(', ')} is no plain data file`);
  const files = wanted.map((c) => c.file);

  const older = await gh(['pr', 'list', '--label', DATA_LABEL, '--state', 'open', '--base', 'main', '--json', 'number,isCrossRepository', '--jq', '.[] | select(.isCrossRepository | not) | .number']);
  if (older.code) return held(`the open data pull requests are not listed (exit=${older.code})`);
  const closeOlder = async (why) => { for (const number of lines(older)) await gh(['pr', 'close', number, '--delete-branch', '--comment', why]); };
  if (!files.length) {
    if (!withCode.size) await closeOlder('Main has this data by now.');
    log('main', withCode.size ? 'gets nothing this run: what it lacks is named above' : 'has the newest data');
    return { outcome: 'current' };
  }

  const lane = await openLane();
  if (lane.code) return held(`no worktree for ${lane.branch} (exit=${lane.code})`);
  let sha;
  try {
    prepare(lane.worktree);
    for (const args of [
      ['restore', `--source=${source}`, '--staged', '--worktree', '--', ...files],
      ['commit', '-m', `chore(data): nightly data ${date}`, '-m', trailers],
      ['push', 'origin', lane.branch],
    ]) {
      const r = await gitIn(lane.worktree, args);
      if (r.code) return held(`git ${args[0]} of the data branch exit=${r.code} ${lastLine(r)}`);
    }
    sha = (await gitIn(lane.worktree, ['rev-parse', 'HEAD'])).stdout.trim();
  } finally {
    await dropLane(lane);
  }

  await gh(['label', 'create', DATA_LABEL, '--color', '0E8A16', '--description', 'Data a nightly refresh run puts on main by itself', '--force']);
  const created = await gh(['pr', 'create', '--base', 'main', '--head', lane.branch, '--label', DATA_LABEL, '--title', `chore(data): nightly data ${date}`, '--body', bodyOf({ files, source, date })]);
  const url = lines(created).find((l) => l.startsWith('https://'));
  if (created.code || !url) {
    await dropRemote(lane.branch);
    return held(`no pull request for ${lane.branch} (exit=${created.code}) ${lastLine(created)}`);
  }
  log('main', `opened ${url} with ${files.length} data file(s)`);
  await closeOlder(`${url} holds these changes too.`);

  const id = await testRun({ gh, sleep, branch: lane.branch, sha });
  if (!id) return held('the online tests did not start', url);
  await gh(['run', 'watch', id, '--interval', WATCH_SECONDS, '--exit-status'], { timeout: CHECKS_MS });
  const result = await gh(['run', 'view', id, '--json', 'conclusion,headSha', '--jq', '.conclusion + " " + .headSha']);
  if (result.code || result.stdout.trim() !== `success ${sha}`) return held('the online tests did not pass', url);
  const merged = await gh(['pr', 'merge', url, '--squash', '--delete-branch', '--match-head-commit', sha]);
  if (merged.code) return held(`the merge was refused (exit=${merged.code}) ${lastLine(merged)}`, url);
  log('main', `merged ${url}`);
  const after = await takeMain();
  if (after) log('main', `waits: ${after.why}`);
  return { outcome: 'merged', url };
}

/** The oldest commit main got since it last met `work` that did not come from `work`, or null. One that did is a squash
 *  merge, with the very tree of a commit of `work` newer than the one merged before it (the oldest such, so that later
 *  merges still find theirs), or a landing of data, with every file it changed as `work` has it now. */
export async function ownCommit({ git, work }) {
  const met = (await git(['merge-base', work, 'origin/main'])).stdout.trim();
  const theirs = lines(await git(['log', '--first-parent', '--reverse', '--format=%H %T', `${met}..origin/main`])).map((l) => l.split(' '));
  const ours = lines(await git(['log', '--reverse', '--topo-order', '--format=%H %T', `${met}..${work}`])).map((l) => l.split(' '));
  let last = null;
  const isNewer = async (commit) => !last || (commit !== last && (await git(['merge-base', '--is-ancestor', last, commit])).code === 0);
  const squashOf = async (tree) => {
    for (const [commit, its] of ours) if (its === tree && await isNewer(commit)) return commit;
    return null;
  };
  for (const [commit, tree] of theirs) {
    const merged = await squashOf(tree);
    if (merged) { last = merged; continue; }
    const { stdout } = await git(['diff', '-z', '--name-only', '--no-renames', `${commit}^1`, commit]);
    const files = stdout.split('\0').filter(Boolean);
    if (files.length && (await git(['diff', '--quiet', commit, work, '--', ...files])).code) return commit;
  }
  return null;
}

/** The commits of `source` that main holds under another id: a squash merge leaves main a commit with the very tree of the
 *  commit it merged, and with it all that commit's history. A commit made on top of that main commit only went back to its
 *  state, so it is none of them. */
async function squashed({ git, source }) {
  const pairs = async (...range) => lines(await git(['log', '--format=%H %T', ...range])).map((l) => l.split(' '));
  const onMain = new Map();
  for (const [commit, tree] of await pairs('--first-parent', 'origin/main')) onMain.set(tree, [...(onMain.get(tree) ?? []), commit]);
  const found = [];
  for (const [commit, tree] of await pairs(source, '--not', 'origin/main')) {
    for (const squash of onMain.get(tree) ?? []) {
      if ((await git(['merge-base', '--is-ancestor', squash, commit])).code === 1) { found.push(commit); break; }
    }
  }
  return found;
}

/** The data files that commits main lacks changed together with code. What a merge itself changed, unlike every parent,
 *  counts as changed with the code that met there. */
async function changedWithCode({ git, source, isData }) {
  const range = [source, '--not', 'origin/main', ...await squashed({ git, source })];
  const commits = lines(await git(['rev-list', '--no-merges', ...range]));
  const found = new Set();
  for (const merge of lines(await git(['rev-list', '--merges', ...range]))) {
    const { stdout } = await git(['diff-tree', '-r', '-c', '-z', '--no-commit-id', '--name-only', merge]);
    for (const f of stdout.split('\0').filter(isData)) found.add(f);
  }
  for (const commit of commits) {
    const { stdout } = await git(['diff-tree', '-r', '-z', '--no-commit-id', '--name-only', '--no-renames', '--root', commit]);
    const files = stdout.split('\0').filter(Boolean);
    if (!files.every(isData)) for (const f of files.filter(isData)) found.add(f);
  }
  return found;
}

async function testRun({ gh, sleep, branch, sha }) {
  for (let n = 0; n < RUN_LOOKUPS; n += 1) {
    await sleep(RUN_LOOKUP_MS);
    const r = await gh(['run', 'list', '--workflow', WORKFLOW, '--branch', branch, '--commit', sha, '--event', 'pull_request', '--limit', '1', '--json', 'databaseId', '--jq', '.[].databaseId']);
    if (!r.code && lines(r)[0]) return lines(r)[0];
  }
  return null;
}

const bodyOf = ({ files, source, date }) => [
  '## Summary',
  '',
  `The data the nightly refresh of ${date} tested and pushed, from commit ${source}. It holds no code.`,
  '',
  ...files.map((f) => `- \`${f}\``),
  '',
  '## Evidence',
  '',
  'The full tests passed on that commit. The run merges this by itself once the online tests pass here; otherwise it stays open and the run reports it.',
  '',
  'Refs #31',
].join('\n');
