# Bar layout preview

Tools > Preview bar layout shows where each spell, item and TAUR macro belongs by its role, per bar
and slot, as current -> proposed. It is a preview only: nothing on the bars changes. The run checks
the proposal against the fixed-slot tables: the main-bar keys by role (`Layout.KEYS`) and each plan
macro's `bar` (`data/research/shared-macros.json`: TAUR_EatDrink `bar: 12`, TAUR_Panic `bar: false`,
mouse button `BUTTON5`).

## Parts

- **P1.** Dialog: "Bar layout preview" opens, its first line `Proposed bar layout for <spec>. A preview: nothing on your bars changes.`
- **P2.** Rows: per bar, `<slot label>: <current> -> <proposed>`, or `(keeps)` when they match.
- **P3.** Only role spells move: every other action, TAUR_EatDrink and TAUR_Panic included, keeps the slot it has (`(keeps)`); TAUR_Panic is also named by its mouse button.
- **P4.** Journal: a `bar-layout-preview preview` entry with `slots=<slot>=<kind>:<name>,...`.
- **P5.** No roles: without bar roles the Tools tab says `No bar roles in the plan: run node tools/plan.mjs, then /reload.`

## Sub-features

none

## Entry points

- Tools tab button "Preview bar layout": driven
- `/taur combat preview` typed in chat: driven

## Reset

None needed: the preview writes nothing to the bars.

## Drive

Preconditions: `addon/Tauracle/Generated/Plan.lua` holds `barRoles` for this character (`node tools/plan.mjs`, then `/reload`); the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open Tools: `/taur tools` (Return, type, Return). Result: the "Tauracle" window's Tools tab with a "Preview bar layout" button.
3. Preview: `left_click` on "Preview bar layout". Result: a dialog titled "Bar layout preview" whose first line starts `Proposed bar layout for`.
4. Read the main bar: `zoom` on the dialog. Result: a Main bar row for key 12 whose proposed action is TAUR_EatDrink.
5. Close it: `left_click` on "Close". Result: the dialog is gone.
6. Preview by command: `/taur combat preview`. Result: the same dialog opens again; close it as in step 5.
7. Save the journal: `/reload`. Result: the UI reloads into the world.
8. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind bar-layout-preview --last`. Result: `bar-layout-preview preview changes=<n> ... slots=<list>` where `<list>` holds `12=macro:TAUR_EatDrink` and TAUR_Panic on the slot it had before the preview (none when it was on no slot).
9. **Proof.** Result: the dialog of step 4 and the slots of step 8 agree with the fixed-slot tables. Captures: screenshot, logs

## Apply and Undo

Writes, each only after the owner's yes in chat for this apply:

1. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step bar-layout-apply --attended --yes`. Exit 4 stops.
2. Open the preview (Drive step 2 or 6), then `left_click` on "Apply this layout". Result: `Applied the bar layout: <n> of <n> changes made.`
3. `/reload`, then `node tools/journal.mjs --character Turok --kind bar-layout --last`. Result: `bar-layout apply changes=<n> failed= ... writes=<m>/<m>`.
4. Undo: gate `--step bar-layout-undo --attended --yes`, then Tools tab "Undo bar layout".

## Gotchas

- Next to "Preview bar layout" sit "Set up combat again" and "Undo last setup", which do change the bars. Click by the exact label.
