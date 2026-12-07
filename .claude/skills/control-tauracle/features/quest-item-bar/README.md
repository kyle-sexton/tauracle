# Quest item bar

A row of buttons right of the step frame for the usable quest items in the bags: the route step's item or
hearthstone first, then items for the nearest quests, then items that start a quest. The player clicks
them; Tauracle never uses an item. Right-click hides one; hidden when there are none.

## Parts

- **P1.** Bar: up to "Quest item bar buttons" (default 4) buttons right of the step frame; the Now tab names the items that do not fit.
- **P2.** Tooltip: hovering a button shows its quest and what to do.
- **P3.** Hide: right-click takes an item off and lists it under Settings > Automation "Hidden quest items".
- **P4.** Journal: `helper item-bar` with `items=`, `helper item-hidden` with `item=`, `helper item-bar-place` after a drag.

## Sub-features

none

## Entry points

- The bar's buttons, hovered: driven
- The Now tab's quest item bar switch: not driven: a Settings write
- Right-click to hide: not driven: a Settings write

## Reset

None needed: the drive reads only.

## Drive

Preconditions: a quest item in the bags; Settings > Automation "Quest item bar" on; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Find the bar: `zoom` right of the step frame. Result: the buttons (P1).
3. Hover the first button. Result: its tooltip (P2).
4. Save the journal: `/reload`. Result: the UI reloads into the world.
5. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind helper --last`. Result: the last `helper` entry (P4).
6. **Proof.** Result: provisional, from source until a live drive: the items step 5 names are the ones the bar shows. Captures: screenshot, logs

## Gotchas

- Items the game's quest tracker already shows are left out unless "Also show items the quest tracker shows" is on.
- The bar changes only out of combat.
- Every Result here is read from source and unproven until a live drive.
