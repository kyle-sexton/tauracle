# Commands

Use the linked tools for flags. See [route and refresh decisions](policy.md) before changing a route rule or publishing a nightly run.

## Checkout and tests

- Run `lefthook install` once per clone. Hooks check staged changes and secrets. Run `npm test` separately for Node and Lua specs, Lua 5.1 limits and addon scans. Tests requiring installed game data run only in a built checkout.
- Use `git config blame.ignoreRevsFile .git-blame-ignore-revs` to skip formatting commits in blame.
- After a workflow change, update the lock with `gh actions-lock --no-narrow --no-interactive`. Use `--relock` to take newer shared actions.

## Building for the game

1. [Vendor](../tools/vendor.mjs) the libraries, textures and icons from the install.
2. Run `node tools/forever.mjs --daily` to update changed inputs. [Daily steps](../tools/forever/daily.mjs) include installed source extraction, player records, the quest database and release checks.
3. Build the data addon with `node tools/data.mjs` and the plan with `node tools/plan.mjs`. Live research wins a date tie with tracked research. The plan refuses older inputs. Use [quest parity](../tools/data/quests-parity.mjs) to compare the shipped answers with the installed database. Drop rates come only from the store.
4. Run `node tools/route.mjs` for the faction guides. Build the aggregate with `node tools/route.mjs --aggregate` **after** data and plan. [Route audit](../tools/route-audit.mjs) checks every step. Its known-list options rewrite test fixtures.
5. Run `node tools/link.mjs` after the first build to link the playable addons into the game. [Build inputs](../tools/link.mjs) stay outside the game.

## Route and character evidence

- [Route bench](../tools/route-bench.mjs) compares guides and aggregate through the addon's route logic. [Calibrate](../tools/calibrate.mjs) measures model inputs from the Journal. The bench revisits held quests from the start of the guide each time. In game they return as stops along the way.
- Feed [character state](../tools/character-state.mjs) to the [route walk](../tests/route-walk/run.mjs) to replay progress from saves. Use [replay bars](../tools/replay-bars.mjs) for form keys with real saves, macros and Forever spells.
- After `/reload`, inspect the [Journal](../tools/journal.mjs), [bags and gear](../tools/ask.mjs), [quest log](../tools/questlog.mjs) or [death history](../tools/deaths.mjs). [Watch](../tools/watch.mjs) alone reads the chat log.
- With the game closed, [snapshot](../tools/snapshot.mjs) the `/taur dump quests all` save to refresh the reference for [headless quest tests](../tests/questie-headless.test.mjs) and acknowledge the dump. [Quest database](../tools/questie.mjs) can compare the two sets of rows.
- [Observed](../tools/observed.mjs) records quest requirements from saves. [NextStep](../tools/nextstep.mjs) refreshes the seed after a new release. [Spell supersedence](../tools/spell-supersede.mjs) derives redundant spells from client tables.

## Collection and refresh

- [Forever](../tools/forever.mjs) runs collectors in cost order and [normalizes](../tools/forever/normalize.mjs) records into the store. A concurrent run can exit successfully without collecting. Check `.work/forever-run.log` and the completeness report before relying on a refresh.
- Use [sources](../tools/forever/sources.mjs) for release changes and [accuracy](../tools/forever/accuracy.mjs) for disagreements with field precedence. [Consensus](../tools/consensus.mjs) resumes interrupted comparisons and writes overrides for differences from the quest database.
- [Web caching](../tools/web.mjs) uses the configured request and credit limits. [Full pages](../tools/forever/pages.mjs) cost one credit each. [ForeverDB](../tools/forever/foreverdb.mjs) needs the local API key.
- [Schedule](../tools/schedule-refresh.ps1) the [nightly run](../tools/refresh-run.mjs). Inspect `data/refresh-run.log` for held outputs. Use [refresh](../tools/refresh.mjs) for individual research and promotion steps.
