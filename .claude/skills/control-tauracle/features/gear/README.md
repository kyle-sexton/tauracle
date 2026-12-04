# Gear

The Gear tab shows the last gear check: every item in reach (worn, in the bags, and at an open
merchant, loot, quest reward or auction house) scored for the character's spec, its upgrades, and
where Pawn disagrees. Check gear runs one by hand; with "Check gear automatically" on, one also runs
when those windows open and when the bags change.

## Parts

- **P1.** Before any check: a "Gear check" section, its intro line, then "No gear check yet this session." (or "Checking every item in reach..." while it runs).
- **P2.** After a check: `Gear check at <time>, <trigger>` (`by hand` for Check gear) with `Checked <n> items in reach (<w> worn, <b> in bags...): <g> gear, <x> not gear.` and `Pawn compared <c> of the <g> gear items: agrees on <a>, disagrees on <d>.`.
- **P3.** Upgrades: `<item>: <line>` per upgrade, else "None of the items checked is an upgrade."; "Pawn disagrees" lists `<item>: Tauracle says ..., Pawn says ...` when any.
- **P4.** Notice: a check by hand ends with `Tauracle: checked <n> items (Pawn agrees on <a>, disagrees on <d>); /reload to save`.
- **P5.** Busy: a second check by hand while one runs says `Tauracle: a gear check is already running.`.
- **P6.** Journal: a `gear-check` entry with `source=manual items=<n> compared=<c> agree=<a> disagree=<d>`.

## Sub-features

none

## Entry points

- `/taur check gear` typed in chat: driven
- Tools tab button "Check gear": driven
- `/taur gear` typed in chat (the tab, no check): driven
- An automatic check when a merchant, loot, quest reward or auction house opens or the bags change: not driven: needs one of those windows opened in the run

## Reset

None needed: a check writes only Journal entries.

## Drive

Preconditions: the screen is in-world; no merchant, loot or quest window is open.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the tab: `/taur gear`. Result: the "Tauracle" window on Gear with a "Gear check" section, or the last check's `Gear check at ...` section.
3. Check by command: `/taur check gear`. Result: the Gear tab shows "Checking every item in reach..." then `Gear check at <time>, by hand`; the Now tab's Alerts get the P4 notice.
4. Read the result: `zoom` on the Gear tab. Result: the P2 lines and an "Upgrades" section.
5. Check by button: `/taur tools`, then `left_click` on "Check gear". Result: the window opens on Gear and a new `Gear check at <time>, by hand` section replaces the last.
6. Save the journal: `/reload`. Result: the UI reloads into the world.
7. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind gear-check --last`. Result: a `gear-check` line with `source=manual` and `items=<n>` equal to the `<g> gear` count of step 4.
8. **Proof.** Result: provisional, from source until a live drive: the Gear tab's counts of step 4 match the journal line of step 7. Captures: screenshot, logs

## Gotchas

- The Tools tab's "Check gear" sits beside "Rerun setup", "Set up combat again" and "Undo last setup", which change data. Click by the exact label.
- A check by hand right after another starts none and prints the P5 line; wait for the first notice.
- Every Result here is read from source and unproven until a live drive.
