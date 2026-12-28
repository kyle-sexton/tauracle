# Route and refresh decisions

## Keeping a route change

Compare both factions with the default model in [route-bench](../tools/route-bench.mjs).
For **each** faction, hours for levels 1–30 must fall. Hours for levels 30–60, orphaned
accepts (never turned in) and late accepts (after their turn-in band) must each stay flat
or fall. Report expected deaths alongside hours. They do not decide the result
(owner, 2026-12-13). Use as-played runs for diagnosis only.

Exclude the cost of mandatory quests from the comparison. Keep mount quests and all
class quests that teach an ability, at any level (owner, 2026-12-11).

## Publishing a nightly refresh

The game checkout accepts data commits only on its configured refresh branch
(default `main`). Commit generated outputs in a linked worktree beside the checkout
(fast-forwarding tested data onto the refresh branch, or holding failing outputs on
`refresh/<date>-data` without switching branches in the main checkout). Fail on the
wrong branch. Never push `main` or land a repair directly.

- After the full local tests pass, publish only plain JSON data changes on a fresh
  `refresh/<date>-<HHMM>` branch with a `nightly-data` PR. Close superseded open data PRs.
- Base repairs on `origin/main`. Require a passing build, full tests and an independent
  review that the fix addresses the failure without weakening checks. Publish on
  `refresh/<date>-repair` with a `nightly-repair` PR.
- [Squash-merge automatically](../tools/refresh-main.mjs) only after
  [PR checks](../.github/workflows/pr-require-checks.yml) pass on the tested commit.
  If checks fail or never start, or GitHub refuses the merge, leave the PR open and
  fail the run. Mark failed repairs `needs-review` for a person.
- Sync a merged repair immediately when the game is closed and the checkout clean,
  then rebuild, retest and publish the held outputs. Otherwise defer to a later sync.
  Rejoin `main` to `origin/main` immediately if files match, otherwise with the game
  closed. Preserve conflicting commits on a local `refresh/<date>-push` branch.
