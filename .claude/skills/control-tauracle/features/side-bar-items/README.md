# Side-bar items

The bar layout preview also proposes items the character carries and the mount (Hearthstone, mount,
potions, food and drink, bandages, profession items) for empty buttons of Bar 2 to Bar 5, never the main
bar. An item a TAUR macro already uses is left to it. Apply places them; Undo takes them off.

## Parts

- **P1.** Rows: `Bar <n> button <k>: empty -> <item> (item)` or `(mount)` in the preview.
- **P2.** Left out: `Left to the TAUR macro that uses it: <item> (<macro>)`.
- **P3.** Off: with Settings > Combat "Fill empty side-bar slots with items" off, no `(item)` or `(mount)` row.

## Sub-features

none

## Entry points

- Tools tab button "Preview bar layout" or `/taur combat preview`: driven
- Apply this layout: not driven here: the bar layout preview feature owns the apply

## Reset

None needed: the preview writes nothing to the bars.

## Drive

Preconditions: an empty button on Bar 2 to Bar 5; an item from the list in the bags; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Preview: `/taur combat preview`. Result: the "Bar layout preview" dialog with P1 rows.
3. Close it: `left_click` on "Close". Result: the dialog is gone.
4. Save the journal: `/reload`. Result: the UI reloads into the world.
5. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind bar-layout-preview --last`. Result: `slots=` lists the item slots step 2 showed.
6. **Proof.** Result: provisional, from source until a live drive: every P1 row names an empty side-bar button. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
