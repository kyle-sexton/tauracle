# Tauracle

A personal World of Warcraft (Forever flavor, client 1.60.1, interface 16001) addon, plus the Node
tooling Claude runs outside the game. The addon advises; it never acts for the player.

## Layout

- `addon/Tauracle/`: the in-game addon. `Core/`, `Kernel/`, `Adapters/<port>/`, `Display/`, `Features/<slice>/`, `Sources/<source>/`.
- `addon/Tauracle_Data/`, `addon/Tauracle_Route<Faction>/`: data addons `tools/data.mjs` and `tools/route.mjs` generate. The quest database copy `tools/vendor.mjs` makes is a build input the game does not load (`BUILD_INPUTS` in `tools/link.mjs`). All are git-ignored; rerun the tool instead of editing one.
- `tools/`: Node scripts (ESM, no build step). `tests/`: `node --test` suites; `tests/lua/*.spec.lua` run in wasmoon.

## Commands

Full flags and options live in [docs/commands.md](docs/commands.md).

- `lefthook install` / `npm test`: install hooks; run all Node + wasmoon Lua specs, Lua 5.1 lint/limits (`tools/lua51-limits.mjs`), and acting-call scan (pre-push runs `npm test`).
- `node tools/link.mjs [--check]` / `node tools/vendor.mjs`: link `addon/*` (excluding `BUILD_INPUTS`) into `Interface/AddOns`; copy quest DB, map libs, and icons from the install.
- `node tools/plan.mjs [--overrides <quests.json>]`: generate `addon/Tauracle/Generated/Plan.lua` from the newer of `data/research/` and `data/live/research/` (live wins a tie) plus `data/overrides/quests.json`.
- `node tools/forever.mjs --daily [--full|--report]`, `tools/forever/extract.mjs`, `tools/forever/eglink.mjs`, `tools/forever/accuracy.mjs`, `tools/forever/sources.mjs [--releases]`, `tools/questie.mjs`: refresh and merge Forever data into `data/forever/store` and `data/quests/<faction>/`.
- `node tools/data.mjs` / `node tools/data/quests-parity.mjs`: compile `addon/Tauracle_Data/` from the vetted store and installed addons; check quest parity.
- `node tools/route.mjs [--aggregate]`: compile `addon/Tauracle_Route<Faction>/Route.lua` (or `Aggregate.lua` after `tools/data.mjs` and `tools/plan.mjs`).
- `node tools/route-bench.mjs [--as-played ...]`: route yardstick (issue #25). Keep a route rule change only if both factions' 1-30 hours fall and 30-60 hours, orphaned accepts, and late accepts do not rise (expected deaths do not decide: owner, 2026-12-13), excluding class quests that teach an ability and mount quests (owner, 2026-12-11: never leave out a class quest that teaches an ability, at any level).
- `node tools/calibrate.mjs`, `tools/character-state.mjs`, `tests/route-walk/run.mjs`, `tools/journal.mjs`, `tools/ask.mjs`, `tools/deaths.mjs`, `tools/replay-bars.mjs`, `tools/snapshot.mjs`: character diagnostics, calibration, bar replay, and fixture dumps.
- `node tools/refresh-run.mjs` / `tools/refresh-main.mjs`: nightly scheduled refresh on `main` in the game checkout; its data goes out by a PR squash-merged once its online tests pass (never a direct push), and a repair a second claude judged sound by a `nightly-repair` PR squash-merged the same way (`needs-review` and left open when its online tests or merge fail).

Driving the addon in the running game (computer use, read-back, write gates): `.claude/skills/control-tauracle/` (read by `/app-control:drive`).

Machine settings live in `tauracle.config.json` (git-ignored); start from `tauracle.config.example.json`.

## Rules

- The repository is public. Credit ForeverDB in the README; name another source in prose only where its licence asks for it (`addon/Tauracle/THIRD-PARTY.txt`) or a command needs the name. Never commit a paid guide, or output built from one.
- Reference a function listed in `tools/acting-apis.json` `apis` only as a bare call to an approved `automation` entry, made from the one ClientApi file that entry maps to; that excludes storing or passing it, reading it through `_G` or a local alias of its table, and quoting its name. The scan in `npm test` fails on anything else.
- The game runs Lua 5.1; the tests run Lua 5.4. Write 5.1 only; the lint rejects 5.2+ syntax.
- Only `Core/ClientApi/<Area>.lua` calls game APIs (one area file per concern, all filling `ns.ClientApi`); slices read data through their port.
- A spec names the addon files it needs with `-- loads: <path>` lines; the spec runner (`tests/run-lua-specs.test.mjs`) loads only the files listed there.
- CI runs `npm test` (`.github/workflows/test.yml`) alongside Biome, `typos`, `actionlint`, and `node tools/comment-lint.mjs` (`.github/workflows/lint.yml`).
- Game facts (spells, forms, talents, XP, quests, items) come from Forever data (`data/forever/`, SavedVariables, Blizzard Forever notes) and verified consensus research; Classic 1.12 behavior is never evidence. Mark anything unsettled UNVERIFIED with its in-game check.
- A bar, macro or layout change is ready only after it passes on the owner's real character data (SavedVariables, `macros-cache.txt`), not just fixture specs.
- Issue titles follow [issue-tracker.md](https://github.com/melodic-software/standards/blob/main/standards/process/issue-tracker.md#issue-titles); as a personal-account repository without native Issue Types, express the type axis through labels.
