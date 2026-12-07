# Play modes

The TAUR macros follow the group: out of combat, Tauracle reads the group (size, dungeon or raid, whether
someone else tanks) and rewrites the TAUR macro bodies for Solo, Group, Tank or Healer play. Only macro
text changes; the bars never move. "Play mode" Auto follows the group; any other choice holds that mode.

## Parts

- **P1.** Mode line: the step frame and the Now tab show `Mode: <mode>`, `Mode: <mode> (your choice)` or `Mode: auto off`.
- **P2.** Switch: a group change, out of combat, rewrites the TAUR macro bodies for the new mode.
- **P3.** Journal: one `mode-switch <reason>` entry per switch, with the macros edited or why none was.

## Sub-features

none

## Entry points

- The Mode line on the step frame or the Now tab, clicked to cycle the mode: not driven: a cycle is a Settings write
- Settings > Combat "Switch macros by group" and "Play mode": not driven: Settings writes
- Joining or leaving a group: not driven: needs another player

## Reset

None needed: the drive reads only.

## Drive

Preconditions: the plan has bar roles; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the Now tab: `/taur now`. Result: the Mode line (P1).
3. Save the journal: `/reload`. Result: the UI reloads into the world.
4. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind mode-switch --last`. Result: the last switch, if any (P3).
5. **Proof.** Result: provisional, from source until a live drive: the mode step 2 shows matches step 4's last switch. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
