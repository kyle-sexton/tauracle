# Quests

The Quests tab is one list: the quest log in a chosen view (Next up, By zone, By level, Nearest), grouped under
headers that collapse, each quest with its level, progress, triage status, zone and distance. Each row has a keep
toggle and, while abandoning is on, an X that abandons that quest after a confirm. One button on top abandons every
quest not worth finishing after one confirm, out of combat and never with Ctrl held.

## Parts

- **P1.** List: a "Quest log (<n>)" section with a View dropdown, then a header per group `[-] <group> (<n>)` (`[+]` while collapsed), each row `[<level>] <name>  <status>` with zone and distance on the right; status is `<done>/<of> done` and one of Keep, Kept, Turn in on the way, Ready to turn in, Not worth finishing. With no quests: "No open quests in your log.".
- **P2.** Why: the "Why is a quest not shown?" section's Quest id box and Why button answer under `Why quest <id>`.
- **P3.** Bulk button: `Abandon all not worth finishing (<n>)` under the View dropdown, shown only while "Offer to abandon quests not worth finishing" is on; with it off the list says where to turn it on, and no row has an X.
- **P4.** Confirm: a dialog "Abandon quests?" listing each quest and why, buttons `Abandon <n>` and "Not now"; a row's X asks `Abandon [<level>] <name>?` with what is lost, buttons "Abandon" and "Not now".
- **P5.** Abandon: each quest is abandoned, a notice `Tauracle: abandoned <n> quest[s]: <names>`, and one `quest-abandon quest:<id>` entry each with `result=abandoned` (`chosen=true` from an X).
- **P6.** Refused: in combat or with Ctrl held nothing is abandoned and `quest-abandon` journals `result=combat` or `result=ctrl`.
- **P7.** Journal: a `quest-triage log` entry each time the sort changes; `quest-view` on a view change or Reset view; `quest-keep` on a keep toggle.

## Sub-features

none

## Entry points

- `/taur quests` typed in chat: driven
- `/taur orphans` typed in chat (the same tab, journals `route-orphans`): driven
- The View dropdown, a group header, Reset view: not driven: from source until a live drive
- The "Abandon all not worth finishing (<n>)" button and its confirm: driven
- A row's X and keep toggle: not driven: from source until a live drive
- The Why button with a quest id: driven
- Holding Ctrl on the Abandon click: not driven: needs a hold_key ctrl proven during the click

## Reset

None: an abandoned quest leaves the log and its quest items go with it; it can only be taken again from its giver. `Data: none` in the hub. The view and collapsed groups go back to their defaults with Reset view.

## Drive

Preconditions: the owner is present in this session and agrees to abandon the quests the confirm lists; at least one row says Not worth finishing; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the tab: `/taur quests`. Result: the Quests tab with P1's list and "Why is a quest not shown?".
3. Ask why: `left_click` the Quest id box, `type` an id from step 2, `left_click` "Why". Result: a `Why quest <id>` section with `<name> (<id>) is available to you.` or one line per rule.
4. Open the confirm: `left_click` on `Abandon all not worth finishing (<n>)`. Result: the "Abandon quests?" dialog lists the rows step 2 marked Not worth finishing.
5. Show the owner: `screenshot` of the dialog. Result: the owner reads the list and says yes in chat, or the run clicks "Not now" and stops.
6. Gate the write: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step quests-abandon-confirm --attended --yes`. Result: exit 0; exit 4 stops the drive (click "Not now").
7. Abandon: `left_click` on `Abandon <n>`. Result: the P5 notice, and no row says Not worth finishing.
8. Save the journal: `/reload`. Result: the UI reloads into the world.
9. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind quest-abandon`. Result: one `quest-abandon quest:<id> ... result=abandoned` line per listed quest.
10. **Proof.** Result: provisional, from source until a live drive: the quests in step 9 are those step 4 listed and no longer in the Quests tab. Captures: screenshot, logs

## Gotchas

- Never click `Abandon <n>` or `Abandon` without the owner's yes in this session; an abandon cannot be undone.
- The dialog does not close on Escape: answer "Not now".
- Every Result here is read from source and unproven until a live drive.
