# Quests

The Quests tab sorts the quest log into Turn in on the way, Ready to turn in elsewhere, Not worth
finishing and Keep, each quest with why. Not worth finishing carries one button that, after one
confirm, abandons exactly the quests it lists, out of combat and never with Ctrl held.

## Parts

- **P1.** Triage: sections `<part> (<n>)`, each line `[<level>] <name> (<id>): <reason>`; with no quests, "Quest log" says "No open quests in your log.".
- **P2.** Why: the "Why is a quest not shown?" section's Quest id box and Why button answer under `Why quest <id>`.
- **P3.** Abandon button: `Abandon these <n>` under "Not worth finishing (<n>)", shown only while "Offer to abandon quests not worth finishing" is on.
- **P4.** Confirm: a dialog "Abandon quests?" listing each quest and why, buttons `Abandon <n>` and "Not now".
- **P5.** Abandon: each quest still not worth finishing is abandoned, a notice `Tauracle: abandoned <n> quest[s]: <names>`, and one `quest-abandon quest:<id>` entry each with `result=abandoned`.
- **P6.** Refused: in combat or with Ctrl held nothing is abandoned and `quest-abandon` journals `result=combat` or `result=ctrl`.
- **P7.** Journal: a `quest-triage log` entry each time the sort changes.

## Sub-features

none

## Entry points

- `/taur quests` typed in chat: driven
- `/taur orphans` typed in chat (the same tab, journals `route-orphans`): driven
- The "Abandon these <n>" button and its confirm: driven
- The Why button with a quest id: driven
- Holding Ctrl on the Abandon click: not driven: needs a hold_key ctrl proven during the click

## Reset

None: an abandoned quest leaves the log and its quest items go with it; it can only be taken again from its giver. `Data: none` in the hub.

## Drive

Preconditions: the owner is present in this session and agrees to abandon the quests the confirm lists; "Not worth finishing" lists at least one quest; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the tab: `/taur quests`. Result: the Quests tab with P1's sections and "Why is a quest not shown?".
3. Ask why: `left_click` the Quest id box, `type` an id from step 2, `left_click` "Why". Result: a `Why quest <id>` section with `<name> (<id>) is available to you.` or one line per rule.
4. Open the confirm: `left_click` on `Abandon these <n>`. Result: the "Abandon quests?" dialog lists the same quests as step 2's Not worth finishing.
5. Show the owner: `screenshot` of the dialog. Result: the owner reads the list and says yes in chat, or the run clicks "Not now" and stops.
6. Gate the write: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step quests-abandon-confirm --attended --yes`. Result: exit 0; exit 4 stops the drive (click "Not now").
7. Abandon: `left_click` on `Abandon <n>`. Result: the P5 notice, and the Not worth finishing section is gone.
8. Save the journal: `/reload`. Result: the UI reloads into the world.
9. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind quest-abandon`. Result: one `quest-abandon quest:<id> ... result=abandoned` line per listed quest.
10. **Proof.** Result: provisional, from source until a live drive: the quests in step 9 are those step 4 listed and no longer in the Quests tab. Captures: screenshot, logs

## Gotchas

- Never click `Abandon <n>` without the owner's yes in this session; an abandon cannot be undone.
- The dialog does not close on Escape: answer "Not now".
- Every Result here is read from source and unproven until a live drive.
