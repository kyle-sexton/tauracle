# Tauracle

A personal World of Warcraft (Forever flavor, client 1.60.1, interface 16001) addon, plus the Node
tooling Claude runs outside the game. The addon advises; it never acts for the player.

## Layout

- `addon/Tauracle/`: the in-game addon. `Core/`, `Kernel/`, `Adapters/<port>/`, `Display/`, `Features/<slice>/`, `Sources/<source>/`.
- `addon/Tauracle_<Source>/`: copies of source addons that must stay their own folder (git-ignored).
- `tools/`: Node scripts (ESM, no build step). `tests/`: `node --test` suites; `tests/lua/*.spec.lua` run in wasmoon.

## Commands

- `lefthook install`: run once per clone; the pre-commit hook it installs is the only comment-lint gate.
- `npm test`: every test, including the Lua specs, the Lua 5.1 lint and compile limits (`tools/lua51-limits.mjs`), and the acting-call scan.
- `node tools/link.mjs [--check]`: link each `addon/*` folder into the game's `Interface/AddOns`.
- `node tools/vendor.mjs`: copy QuestieDB, the map libraries, the zone table and Pawn's scales from the install.
- `node tools/plan.mjs`: write `addon/Tauracle/Generated/Plan.lua` from `data/research/*.json` for each configured character.
- `node tools/route.mjs`: compile RestedXP's Forever guides into `addon/Tauracle_Route<Faction>/Route.lua`, one LoadOnDemand addon per faction that Tauracle loads after login (zone names from QuestieDB's zone table); run `node tools/link.mjs` once after the first run.
- `node tools/journal.mjs --character <name> [--kind <kind>] [--last]`: read the Journal after `/reload`; `--boot` prints the last boot trace (`Core/Boot.lua`).
- `node tools/ask.mjs --character <name>`: the latest gear and bag snapshot.
- `node tools/snapshot.mjs --character <name>`: turn `/taur dump quests` output into test fixtures; `--all` (game closed) turns `/taur dump quests all` into `data/quests/*.json`.
- `node tools/route.mjs [--aggregate]`: compile RestedXP's guides into each faction's `Route.lua`; `--aggregate` builds each faction's `Aggregate.lua` from `data/quests/`.

Machine settings live in `tauracle.config.json` (git-ignored); start from `tauracle.config.example.json`.

## Rules

- Never call, store or pass a function listed in `tools/acting-apis.json` `apis`, by name, through `_G` or as a quoted name. The only exceptions are the approved automations under `automation`, each called from the one ClientApi file it maps to. The scan in `npm test` fails on anything else.
- The game runs Lua 5.1; the tests run Lua 5.4. Write 5.1 only; the lint rejects 5.2+ syntax.
- Only `Core/ClientApi/<Area>.lua` calls game APIs (one area file per concern, all filling `ns.ClientApi`); slices read data through their port.
- A spec names the addon files it needs with `-- loads: <path>` lines.
- The comment lint runs only in the lefthook pre-commit hook; this private repo has no CI workflow for it (owner decision 2026-11-29: a workflow would bill hosted Actions minutes).
