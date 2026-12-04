# Combat setup

Tauracle's offer to set up the plan's TAUR_ macros, their bar slots and mouse buttons in one
confirm, then the loot settings in a second. "Set up combat again" offers it all once more; "Undo
last setup" puts back the bar slots the last setup changed.

## Parts

- **P1.** Offer: a dialog "Set up your combat buttons?" listing the macros, slots and keys it will change, "Nothing changes in combat.", buttons "Set up" and "Not now".
- **P2.** Nothing to offer: the Tools tab's "Combat setup" section says "Combat setup is up to date.", or why it is off or waits on the setup.
- **P3.** Set up: deletes unused TAUR_ macros, edits and creates macros, places slots, sets the listed keys; journal `combat-setup setup created= edits= placed= bindings=`.
- **P4.** Loot: a second dialog "Turn on the loot settings?" with "Turn on" and "Not now" while they are undecided.
- **P5.** Undo: the Tools tab says `Undid the last setup: <n> slots put back.` (or "No setup to undo."); journal `combat-setup undo restored= cleared=`.

## Sub-features

none

## Entry points

- Tools tab buttons "Set up combat again" and "Undo last setup": driven
- `/taur combat` and `/taur combat undo` typed in chat: not driven: the buttons run these commands
- Settings tab action "Set up combat again": not driven: the Tools button reaches the same call
- The offer after the wizard, a level-up, a learned spell or a bag change: not driven: needs that event during the run

## Reset

Partial: Undo puts back the action slots only. Deleted, created and edited macros and set key bindings stay. `Data: none` in the hub.

## Drive

Preconditions: the owner is present; Settings > Combat "Combat setup" is on; the setup is finished; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open Tools: `/taur tools`. Result: the Tools tab with "Set up combat again" and "Undo last setup".
3. Gate the offer: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step combat-setup-set-up-again --attended --yes`. Result: exit 0; exit 4 stops the drive.
4. Offer again: `left_click` on "Set up combat again". Result: the P1 dialog, or a P2 line, which ends the drive.
5. Show the owner: `screenshot` of the dialog. Result: the owner says yes in chat, or the run clicks "Not now" and goes to step 12.
6. Gate the setup: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step combat-setup-confirm-set-up --attended --yes`. Result: exit 0; on exit 4 click "Not now".
7. Set up: `left_click` on "Set up". Result: the dialog closes; if "Turn on the loot settings?" follows, `left_click` "Not now".
8. Save the journal: `/reload`. Result: the UI reloads into the world.
9. Read the setup: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind combat-setup`. Result: a new `combat-setup setup ... placed=<macro>@<slot>,...` line (`sync` or `vitals` lines may follow).
10. Gate the undo: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step combat-setup-undo --attended --yes`. Result: exit 0; exit 4 stops the drive.
11. Undo: `/taur tools`, then `left_click` on "Undo last setup". Result: `Undid the last setup: <n> slots put back.` in the Tools tab.
12. Save the journal: `/reload`. Result: the UI reloads into the world.
13. Read the undo: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind combat-setup`. Result: a `combat-setup undo ... restored=<action>@<slot>,...` line, or `combat-setup declined` after "Not now".
14. **Proof.** Result: provisional, from source until a live drive: each slot step 13 restored is one step 9 placed. Captures: screenshot, logs

## Gotchas

- Neither dialog closes on Escape: answer "Not now".
- "Not now" saves the decline until "Set up combat again".
- Every Result here is read from source and unproven until a live drive.
