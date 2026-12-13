# Tauracle

A personal World of Warcraft (Forever flavor, client 1.60.1, interface 16001) addon, plus the Node
tooling Claude runs outside the game. The addon advises; it never acts for the player.

## Layout

- `addon/Tauracle/`: the in-game addon. `Core/`, `Kernel/`, `Adapters/<port>/`, `Display/`, `Features/<slice>/`, `Sources/<source>/`.
- `addon/Tauracle_Data/`, `addon/Tauracle_Route<Faction>/`: data addons `tools/data.mjs` and `tools/route.mjs` generate. The quest database copy `tools/vendor.mjs` makes is a build input the game does not load (`BUILD_INPUTS` in `tools/link.mjs`). All are git-ignored; rerun the tool instead of editing one.
- `tools/`: Node scripts (ESM, no build step). `tests/`: `node --test` suites; `tests/lua/*.spec.lua` run in wasmoon.

## Commands

- `lefthook install`: run once per clone to install the pre-commit and pre-push hooks.
- `npm test`: every test, including the Lua specs, the Lua 5.1 lint and compile limits (`tools/lua51-limits.mjs`), and the acting-call scan. The pre-push hook runs it.
- `node tools/link.mjs [--check]`: link each `addon/*` folder into the game's `Interface/AddOns`, except the build inputs `tools/link.mjs` names (an earlier link to one is removed).
- `node tools/vendor.mjs`: copy the quest database, the map libraries and the gathering icons from the install.
- `node tools/plan.mjs [--overrides <quests.json>]`: write `addon/Tauracle/Generated/Plan.lua` for every spec in `data/specs.json`, each from the newer of `data/research/` and the refresh job's `data/live/research/` (live wins a tie, so an edit to the tracked file alone can change nothing), plus the quest corrections in `data/overrides/quests.json`. It refuses to write research older than the plan on disk.
- `node tools/forever.mjs --daily [--full]`: the cheap daily Forever data delta (build check, list pages, new or changed pages, gated tooltips, consensus, merged store, report); `--full` forces the full tooltip re-check. `--report` prints completeness, the stale list, and the source table: what each source gives, its version, its records, how often the evidence backs it, and what changed in it and in the installed addons since the last run.
- `node tools/forever/extract.mjs [--source <s>] [--out <dir>]`: read each source addon from the install into `data/forever/out/<source>/` for the merged store.
- `node tools/forever/eglink.mjs`: the open data players' clients recorded (no account): the index, then the files it lists as changed. `node tools/forever/accuracy.mjs` measures every collected source per field against the client and the game record and names any field whose order in `data/authority.json` the numbers contradict. `node tools/forever/sources.mjs [--releases]` records what changed per source and, with `--releases`, which installed addons have a newer public release (it updates none).
- `node tools/data.mjs [--store <dir>] [--addons <Interface/AddOns>] [--extract <dir>] [--report <file>] [--measure]`: compile the vetted store (`data/forever/store`) into `addon/Tauracle_Data/` (zones, mobs, and the quests the QuestSource port reads, with the installed quest database as a build input), the training domain (store trainers and spells, the trainer source extracted into `--extract`, else beside the store, as a build input; `--report` writes its disagreements), plus the gear, gather, travel and survival domains read from the installed source addons (`--addons`, else `wowRoot`), printing each domain's size in bytes; `--measure` adds each file's Lua memory and load time. Run `node tools/link.mjs` once after the first run. `node tools/data/quests-parity.mjs` compares its quest answers with the quest database's.
- `node tools/route.mjs [--aggregate]`: compile the installed Forever guides into `addon/Tauracle_Route<Faction>/Route.lua`, one LoadOnDemand addon per faction that Tauracle loads after login (zone names from the quest database's zone table); `--aggregate` instead builds each faction's `Aggregate.lua` from the quest data the arrow reads (`addon/Tauracle_Data` with `Generated/Plan.lua` laid over it, so run `tools/data.mjs` and `tools/plan.mjs` first). Run `node tools/link.mjs` once after the first run.
- `node tools/route-bench.mjs [--faction <f>] [--from 1] [--to 30] [--source route,aggregate] [--all] [--groups]`: the route yardstick (issue #25): walks the installed guides and the aggregate through the addon's own route for each race start on a time model, with Group quests on the route off (`--groups` turns it on) and one class a race (`--all` walks every race and class pair the quest data in `data/quests` proves) (`MODEL` names each parameter's basis and in-game check), and prints per level band hours, xp/h, zone changes, crossings, turn-ins per stop and threat-held accepts, per run the quests accepted and never turned in and those accepted after their turn-in band, then the quests only one route turns in. A route rule change is kept only if both factions' 1-30 hours fall and their 30-60 hours, orphaned and late accepts do not rise, not counting the cost of quests an owner decision keeps: class quests that teach an ability and mount quests (owner decision 2026-12-11, accepted recommendation: never leave out a class quest that teaches an ability, at any level).
- `node tools/calibrate.mjs --character <name>`: measure the yardstick's model inputs from the character's Journal (flight times against the data, quest XP against its prediction, straight-line speed between logged positions, kill XP against `Fill.MobXp` and the seconds an even mob takes, as the route reads them) into `.work/calibrate/<name>.json`; `route-bench.mjs --kill-seconds <s> --walk-speed <yd/s>` re-runs the comparison at other values.
- `node tools/character-state.mjs --character <name> [--out <file>]`: the character's route state from his saves (level, quest log, turn-ins the guide addon's tracking and the Journal record, abandoned quests, flight paths, spells); `node tests/route-walk/run.mjs [--state <file>] [--to 40] [--show 15]` walks the addon's route from it and prints each step shown.
- `node tools/journal.mjs --character <name> [--kind <kind>] [--last]`: read the Journal after `/reload`; `--boot` prints the last boot trace (`Core/Boot.lua`).
- `node tools/ask.mjs --character <name>`: the latest gear and bag snapshot.
- `node tools/deaths.mjs --character <name> [--last|--all]`: a retrospective per death (attackers, timeline, what you pressed, verdict) and counts by zone and cause.
- `node tools/replay-bars.mjs [--character Turok] [--json]`: run the combat setup and bar layout preview in wasmoon on the character's real save, `macros-cache.txt` and `data/forever` spell list; prints what each form page key casts. `npm test` asserts Turok's Bear keys when those files exist.
- `node tools/refresh-run.mjs`: the nightly run the scheduled task starts (`tools/schedule-refresh.ps1 -Register`): new guide pages, the daily data, the build, and a repair by a headless claude, reviewed by a second one, when the build's tests fail. It commits and pushes on the work branch and logs to `data/refresh-run.log`.
- `node tools/questie.mjs [--faction <faction>]`: load the installed quest database headlessly (wasmoon) once per faction (its faction fixes applied) and write its quests and NPCs to `data/quests/<faction>/*.json`, the quest-database input of `consensus.mjs` and the store; the daily run refreshes it.
- `node tools/snapshot.mjs --character <name>`: turn `/taur dump quests` output into test fixtures.

Driving the addon in the running game (computer use, read-back, write gates): `.claude/skills/control-tauracle/` (read by `/app-control:drive`).

Machine settings live in `tauracle.config.json` (git-ignored); start from `tauracle.config.example.json`.

## Rules

- The repository is public. Credit ForeverDB in the README; name another source in prose only where its licence asks for it (`addon/Tauracle/THIRD-PARTY.txt`) or a command needs the name. Never commit a paid guide, or output built from one.
- Reference a function listed in `tools/acting-apis.json` `apis` only as a bare call to an approved `automation` entry, made from the one ClientApi file that entry maps to; that excludes storing or passing it, reading it through `_G` or a local alias of its table, and quoting its name. The scan in `npm test` fails on anything else.
- The game runs Lua 5.1; the tests run Lua 5.4. Write 5.1 only; the lint rejects 5.2+ syntax.
- Only `Core/ClientApi/<Area>.lua` calls game APIs (one area file per concern, all filling `ns.ClientApi`); slices read data through their port.
- A spec names the addon files it needs with `-- loads: <path>` lines.
- The comment lint runs only in the lefthook pre-commit hook; the CI workflow runs `npm test` alone.
- Game facts (spells, forms, talents, XP, quests, items) come from Forever data (`data/forever/`, SavedVariables, Blizzard Forever notes) and verified consensus research; Classic 1.12 behavior is never evidence. Mark anything unsettled UNVERIFIED with its in-game check.
- A bar, macro or layout change is ready only after it passes on the owner's real character data (SavedVariables, `macros-cache.txt`), not just fixture specs.
- Issue titles follow [issue-tracker.md](https://github.com/melodic-software/standards/blob/main/standards/process/issue-tracker.md#issue-titles); as a personal-account repository without native Issue Types, express the type axis through labels.
