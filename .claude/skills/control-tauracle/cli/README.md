# control-tauracle driver CLI

`node .claude/skills/control-tauracle/cli/tauracle.mjs <command> [flags]`, run from the repository
root. Node 24, no dependencies, no lockfile. It runs the repository's own readers
(`tools/journal.mjs`, `tools/ask.mjs`, `tools/link.mjs --check`) as child processes and writes
nothing. It cannot drive the game: every in-game step is a computer-use action, and each one that
writes runs `allow` first and acts only on exit 0.

| Command | Flags | Exit codes |
|---|---|---|
| `ready` | `--json` | 0 all checks pass; 1 Wow.exe not running, a link not ok, or no save file for the character |
| `journal` | `--kind <journal kind>`, `--last`, `--boot`, `--json` | the reader's: 0 entries printed, 1 none matched |
| `ask` | `--json` | the reader's |
| `config` | `--json` | 0; 4 when a layer loosens a floor |
| `allow` | `--step <id>`, `--attended`, `--yes`, `--spend`, `--trade`, `--send`, `--to <channel>:<name>`, `--dry-run`, `--json` | 0 allowed; 4 refused by a floor; 2 usage error |

Global flags on every command: `--environment <name>`, `--character <name>`, `--kind write|send`
(only tightens; on `journal`, `--kind` is the Journal kind), `--help`. An unknown flag exits 2.

## Floors

Read from `config/defaults.json` at HEAD (`git show HEAD:`); while the file is not tracked at HEAD
every floor is at its built-in safe value and `allow` refuses every step. `config/local.json`, the
environment variables `TAURACLE_SAFETY`, `TAURACLE_ENVIRONMENTS`, `TAURACLE_PINS` (JSON) and the
flags `--spend`, `--trade`, `--send`, `--to` may only tighten: a loosening, or any
`environments` or `pins` from those layers, exits 4 on every command. `allow` needs the step in the
selected environment's committed `writes`; the `live` environment is production, so it also needs
`--attended --yes`, and `--yes` without `--attended` is refused. There is no `sign-in` command: the
owner signs in through Battle.net and no agent ever does.

## Dry runs

- `allow --dry-run`: untrusted. It reads files and runs `git show`; no run has yet watched it touch
  nothing.
