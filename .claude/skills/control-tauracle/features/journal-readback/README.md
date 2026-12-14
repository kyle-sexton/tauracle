# Journal readback

The Journal is Tauracle's record of what it saw and did. The game writes it to the character's
SavedVariables only on `/reload` or logout; the Node readers then print it. Every other feature
reads its proof this way.

## Parts

- **P1.** Load entry: each login or reload journals `load <character> class=... errors=<n> level=<n> ...`.
- **P2.** Kinds: `--kind <kind>` filters, `--last` keeps the newest entry.
- **P3.** Boot trace: `--boot` prints `boots=<n> steps=<n>` and the load milestones.
- **P4.** Gear snapshot: `ask` prints the level, the equipped items by slot and the bags.
- **P5.** Log tab: the window's Log tab lists the newest 60 entries, unsaved ones too.

## Sub-features

none

## Entry points

- `/reload` typed in chat, then the CLI's `journal`, `ask`: driven
- Logout: not driven: the account must never be logged out by an agent
- The window's Log tab (`/taur log`): driven

## Reset

None needed: reading changes no data.

## Drive

Preconditions: the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. See the unsaved log: `/taur log` (Return, type, Return). Result: the Log tab under "Journal, newest first (saved to disk on /reload)".
3. Save: `/reload`. Result: a loading screen, then the world again.
4. Read the load: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind load --last`. Result: exit 0 and `load Turok class=DRUID errors=<n> level=<n> ...`.
5. Read the boot: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --boot`. Result: exit 0 and a first line `boots=<n> steps=<n>`.
6. Read the gear: `node .claude/skills/control-tauracle/cli/tauracle.mjs ask`. Result: a line naming Turok and level, then `Equipped:` and `Bags:`.
7. **Proof.** Result: the load entry of step 4 is newer than any read before step 3, and its `errors=` value is recorded. Captures: logs

## Gotchas

- Reading while the game runs reads the last save, not the live state: always `/reload` first.
- `journal` exits 1 when no entry matches the kind.
