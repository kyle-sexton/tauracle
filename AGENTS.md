# Tauracle

A personal World of Warcraft (Forever flavor, client 1.60.1, interface 16001) addon, plus the Node
tooling that runs outside the game. The addon advises; it acts for the player only through
the automations in its settings, each with its own switch.

## Layout

- `addon/Tauracle/`: the in-game addon (`Core/`, `Kernel/`, `Adapters/<port>/`, `Display/`, `Features/<slice>/`, `Sources/<source>/`).
- `addon/Tauracle_Data/`, `addon/Tauracle_Route<Faction>/`: git-ignored generated addons (`tools/data.mjs`, `tools/route.mjs`); rerun the generator instead of editing output. Build inputs in `tools/link.mjs` (`BUILD_INPUTS`) are not loaded by the game.
- `tools/`: Node ESM scripts (no build step). `tests/`: `node --test` suites; `tests/lua/*.spec.lua` run in wasmoon.

## Commands

See [commands](docs/commands.md) for builds and diagnostics and [owner policy](docs/policy.md) for route changes and nightly PRs. Run `npm test` for all Node and Lua specs, Lua 5.1 lint/limits, and the addon boundary and acting-call scans. Machine settings live in git-ignored `tauracle.config.json` (start from `tauracle.config.example.json`).

## Rules

- The repository is public. Credit ForeverDB in the README; name another source in prose only where its license asks for it (`addon/Tauracle/THIRD-PARTY.txt`) or a command needs the name. Never commit a paid guide, or output built from one.
- Game facts (spells, forms, talents, XP, quests, items) come from Forever data (`data/forever/`, SavedVariables, Blizzard Forever notes) and verified consensus research; Classic 1.12 behavior is never evidence. Mark anything unsettled UNVERIFIED with its in-game check.
- A bar, macro, or layout change is ready only after it passes on the owner's real character data (SavedVariables, `macros-cache.txt`), not just fixture specs.
- Only `Core/ClientApi/<Area>.lua` calls game APIs (one area file per concern, all filling `ns.ClientApi`); slices read data through their port.
- A spec names the files it needs, and `tests/run-lua-specs.test.mjs` gives it only those: `-- loads: <path>` runs an addon file first, `-- defer: <path>` leaves its chunk in `__deferred` for the spec to run, and `-- json: <path> <global>` sets a global to a JSON file's data.
- Issue titles follow [issue-tracker.md](https://github.com/melodic-software/standards/blob/main/standards/process/issue-tracker.md#issue-titles); as a personal-account repository without native Issue Types, express the type axis through labels.
