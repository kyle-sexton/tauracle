export async function squashIntoMain(c, commit) {
  await c.git('push', '-q', 'origin', `${commit}:refs/heads/accept`);
  const squash = await c.gitIn(
    c.origin,
    'commit-tree',
    `${commit}^{tree}`,
    '-p',
    'main',
    '-m',
    'squash of a pull request',
  );
  await c.gitIn(c.origin, 'update-ref', 'refs/heads/main', squash);
  await c.gitIn(c.origin, 'update-ref', '-d', 'refs/heads/accept');
}
