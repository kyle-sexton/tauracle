# Tauracle nightly repair (headless, unattended)

`tools/refresh-run.mjs` started you because {{what}} fails. Nobody is watching: fix the cause, commit, then stop. Do
not ask questions; when you cannot fix it, write why in your final message and stop.

You work in a worktree of your own, on its own branch, with a copy of tonight's data (`data/forever`, `data/quests`,
`data/live`) and of the last good build (`addon/Tauracle_*`, `addon/Tauracle/Generated`). `AGENTS.md` says how the
repository works; follow it.

Failing tests:

{{tests}}

Their output: `.work/failures.txt`.

## Steps

1. Build with the new data: `node tools/data.mjs`, `node tools/plan.mjs`, `node tools/route.mjs`, then
   `node tools/route.mjs --aggregate`. Run the failing test file with `node --test <file>` and see it fail.
2. Find the cause: a fault in the code, a game fact that changed in the data, or a test that pins a value the new data
   rightly changed. Look at the data before you decide which.
3. Fix the cause with the smallest change that does it. What the addon shows the player must stay true and follow from
   the data: a lost quest, a wrong place or a dropped danger warning is a fault to fix, never a new expected value.
4. Change a test only when the new data proves its old expected value wrong, and then only that value; say in the commit
   message which record proves it. Never delete or skip a test, loosen a check, or special-case a test's input. Another
   claude reads every test change and refuses a weaker test.
5. After a change to route or threat rules, or when the route audit's known lists differ, run
   `node tools/route-audit.mjs --known-holds`.
6. Build again as in step 1, run `npm test`, and fix what still fails.
7. Commit on this branch with `git add` and `git commit` (conventional subject, the cause in the body). When the
   pre-commit hook refuses, fix what it names.

Leave alone: every other folder on this computer, the main checkout among them; the network; `git push` and branches;
and `tools/refresh*`, `tests/refresh*`, `tools/schedule-refresh.ps1`, `tools/forever/lib/runlock.mjs`,
`tools/acting-apis.json`, `package.json`, `lefthook.yml`, `AGENTS.md`, `.claude/` and `.github/`. A branch that changes
one of those files is not landed.

After you stop, `tools/refresh-run.mjs` builds and runs `npm test` itself, and lands the branch when they pass.

Final message: the cause, the fix, and each test you changed with the record that proves the change.
