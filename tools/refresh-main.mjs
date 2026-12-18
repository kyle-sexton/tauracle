export const DATA_LABEL = 'nightly-data';
export const REVIEW_LABEL = 'needs-review';
const WORKFLOW = 'test';
const SECOND = 1000;
const MINUTE = 60 * SECOND;
const RUN_LOOKUPS = 20;
const RUN_LOOKUP_MS = 15 * SECOND;
const CHECKS_MS = 40 * MINUTE;
const WATCH_SECONDS = '90';

const lastLine = (r) => `${r.stderr || r.stdout}`.trim().split(/\r?\n/).at(-1) ?? '';
const lines = (r) => r.stdout.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);

/** The run's open pull requests into `base`: [{ number, head, branch, url }], or null when gh cannot list them. */
export async function openPulls({ gh, base }) {
  const r = await gh(['pr', 'list', '--label', DATA_LABEL, '--state', 'open', '--base', base, '--json', 'number,isCrossRepository,headRefOid,headRefName,url',
    '--jq', '.[] | select(.isCrossRepository | not) | "\\(.number) \\(.headRefOid) \\(.headRefName) \\(.url)"']);
  if (r.code) return null;
  return lines(r).map((l) => { const [number, head, branch, url] = l.split(' '); return { number, head, branch, url }; });
}

/** Closes `pulls` with `comment` and deletes their branches. */
export async function closePulls({ gh, pulls, comment }) {
  for (const p of pulls) await gh(['pr', 'close', p.number, '--delete-branch', '--comment', comment]);
}

/** Publishes `sha`, the commit npm test passed on in this checkout, to `base` on origin without pushing `base` itself:
 *  a pull request of it (an open one of the run is reused when it holds `sha` or commits `sha` builds on; others are
 *  closed), the online tests on that very commit, then a squash merge. A commit that changes a file outside `dataPaths`
 *  is code: its pull request gets REVIEW_LABEL and waits for a person. Returns { outcome: 'current' | 'merged' |
 *  'review' | 'held', why?, url?, code? }: 'current' when origin's `base` holds all of it already; a held pull request
 *  stays open. Nothing merges unless the tests ran on the very commit and passed. */
export async function publish({ git, gh, log, sleep, base, sha, branch, date, dataPaths }) {
  const held = (why, url) => { log('publish', `failed: ${why}${url ? `; ${url} stays open` : ''}`); return { outcome: 'held', why, url }; };
  const upstream = `origin/${base}`;
  const fetched = await git(['fetch', 'origin', base]);
  if (fetched.code) return held(`${base} is not fetched (exit=${fetched.code}) ${lastLine(fetched)}`);
  const ahead = await git(['rev-list', '--count', `${upstream}..${sha}`]);
  const differs = ahead.code ? ahead : await git(['diff', '--name-only', '--no-renames', upstream, sha]);
  if (differs.code) return held(`${sha.slice(0, 7)} is not compared with ${upstream} (exit=${differs.code})`);
  if (Number(ahead.stdout) === 0 || !lines(differs).length) {
    log('publish', `${upstream} has all of ${sha.slice(0, 7)} already`);
    return { outcome: 'current' };
  }
  const listed = await git(['diff', '--name-only', '--no-renames', `${upstream}...${sha}`]);
  if (listed.code) return held(`${sha.slice(0, 7)} is not compared with ${upstream} (exit=${listed.code})`);
  const files = lines(listed);
  const code = files.filter((f) => !dataPaths.some((p) => f === p || f.startsWith(`${p.replace(/\/$/, '')}/`)));

  const open = await openPulls({ gh, base }) ?? [];
  let mine = open.find((p) => p.head === sha);
  for (const p of open) {
    if (mine) break;
    if (!(await git(['merge-base', '--is-ancestor', p.head, sha])).code) {
      const moved = await git(['push', 'origin', `${sha}:refs/heads/${p.branch}`]);
      if (moved.code) return held(`git push of ${p.branch} exit=${moved.code} ${lastLine(moved)}`, p.url);
      mine = p;
    }
  }
  const labels = code.length ? [DATA_LABEL, REVIEW_LABEL] : [DATA_LABEL];
  for (const label of labels) await gh(['label', 'create', label, '--color', label === DATA_LABEL ? '0E8A16' : 'FBCA04', '--description', label === DATA_LABEL ? 'Commits a nightly refresh run puts on main by itself' : 'A nightly pull request holding code, which a person merges', '--force']);
  let url;
  if (mine) {
    ({ url, branch } = mine);
    log('publish', `${url} holds ${sha.slice(0, 7)}; it is used again`);
    if (code.length) await gh(['pr', 'edit', url, '--add-label', REVIEW_LABEL]);
  } else {
    const pushed = await git(['push', 'origin', `${sha}:refs/heads/${branch}`]);
    if (pushed.code) return held(`git push of ${branch} exit=${pushed.code} ${lastLine(pushed)}`);
    const created = await gh(['pr', 'create', '--base', base, '--head', branch, ...labels.flatMap((l) => ['--label', l]), '--title', `chore(refresh): nightly refresh ${date}`, '--body', bodyOf({ files, sha, date })]);
    url = lines(created).find((l) => l.startsWith('https://'));
    if (created.code || !url) {
      const dropped = await git(['push', 'origin', '--delete', branch]);
      return held(`no pull request for ${branch} (exit=${created.code}) ${lastLine(created)}; its branch on origin is deleted (exit=${dropped.code})`);
    }
    log('publish', `opened ${url} with ${files.length} changed file(s)`);
  }
  await closePulls({ gh, pulls: open.filter((p) => p !== mine), comment: `${url} holds these changes too.` });
  if (code.length) {
    log('publish', `waits: ${url} holds code (${code.join(', ')}); a person merges it after a review`);
    return { outcome: 'review', why: `it changes code: ${code.join(', ')}`, url, code };
  }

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
  'The full tests passed on that commit in the main checkout. The run merges this by itself once the online tests pass here, unless it changes code; otherwise it stays open and the run reports it.',
  '',
  'Refs #31',
].join('\n');
