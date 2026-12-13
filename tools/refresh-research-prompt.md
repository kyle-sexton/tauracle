# Tauracle research refresh (headless, unattended)

`tools/refresh-run.mjs` started you because the guide text of these cached pages really changed since the last read
(`tools/guide-text.mjs` compares the guide text, not ads, timestamps or markup). Nobody is watching: do the steps
below, then stop. Do not ask questions; when a step is impossible, write why in your final message and stop.

Repository (main checkout, your working directory): `{{repo}}`
Today: `{{date}}`

Changed pages (url, cached copy, research files that cite it):

{{pages}}

## Steps

1. Read only the cached copies listed above (under `data/web-cache/`). Do not fetch web pages, do not run
   `tools/web.mjs`, `tools/refresh.mjs` or firecrawl, and do not read other cached pages.
2. For each research file listed, open its live copy `data/live/research/<file name>`; when there is none, start from
   the tracked `data/research/<file name>`. Compare the facts the file takes from that page (its `sources` entry and the
   items citing that source id: talents, statPriority, weapons, armor, macros, buffs) with the changed page.
3. Update only the facts the page really changed, in `data/live/research/<file name>`: set `asOf` to `{{date}}`, update
   that page's `sources` entry (`published` when the page shows a new update date), and keep every other field and
   item as it is. Keep the schema `tests/research.test.mjs` checks (cited source ids, talent trees, levels, ranks,
   macro rules). When the page changed nothing the file uses, leave the file alone.
4. Run `npm test` in `{{repo}}`; it checks the live copies too. Fix your edits until it reports 0 failures. If a test
   fails for another reason, name it in your final message and continue. Never edit a test, a tool, or any file outside
   `data/live/research/` in the main checkout.
5. When you changed at least one live file, commit the changes on a new branch in a separate worktree:
   - `git -C {{repo}} worktree add -b {{branch}} {{worktree}} feat/wow-forever-addon`; if the branch exists, add a
     suffix (`{{branch}}-2`, `-3`, ...) and a matching worktree path.
   - Copy each changed `data/live/research/<file name>` over `{{worktree}}/data/research/<file name>`.
   - Write the commit message to `{{worktree}}/.work/commit-msg.txt` (create `.work/.gitignore` holding `*` first):
     `chore(research): refresh <files> from <sources> ({{date}})`, then one line per changed fact, then the two lines
     `Co-Authored-By: Claude <noreply@anthropic.com>` and `Claude-Session: headless tauracle-refresh {{date}}`.
   - `git -C {{worktree}} commit -F {{worktree}}/.work/commit-msg.txt -- <the data/research paths>`.
   Never commit in the main checkout, never commit to `main` or `feat/wow-forever-addon`, never `git add -A`, and
   never push. Leave the branch and its worktree in place: after you exit, `tools/refresh-run.mjs` runs `npm test`
   in that worktree, merges the branch into `feat/wow-forever-addon` in the main checkout, pushes that branch and
   removes the worktree. Do not merge, push or remove anything yourself.
6. Final message, one line per item: `changed=<live file> facts=<what changed>` or `unchanged=<live file>`, then
   `branch=<branch> commit=<sha> worktree=<path>` or `branch=none`. The runner reads the last `branch=` line to find
   what to merge, so write it exactly and only once.
