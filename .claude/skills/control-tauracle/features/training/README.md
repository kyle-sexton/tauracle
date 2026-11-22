# Training

What the character can train now, soon and later, in the window's Training tab and on a "What can I
train?" page in the game's spellbook, with a glow on learned spells no action bar holds. Clicking a
trainer spell points the route and its arrow at the nearest class trainer.

## Parts

- **P1.** List: a "What can I train?" section with a Search box, then Available Now, Coming Soon and Not Yet Available (`<group> (<n>)`), or "Nothing left to train.".
- **P2.** Search: typing keeps the rows whose name holds the text, else `No spell matches "<text>".`.
- **P3.** Spellbook page: a book-icon button beside the spellbook's category tabs (tooltip "What can I train?") covers the pages with the same list; "Your bars: Not on your bars: <names>." when any.
- **P4.** Glow: each learned spell on no action bar glows gold in the spellbook.
- **P5.** Trainer click: the Now tab's Alerts get `Tauracle: next step: Train at <trainer>.`, or `Train <spell>: <hearth|fly> to <town>` when the trainer is off this map.
- **P6.** No step: `Tauracle: no class trainer is known to point the arrow at.` or `Tauracle: the route shows no step now ...`.

## Sub-features

none

## Entry points

- `/taur training` and `/taur train` typed in chat: driven
- The spellbook's book-icon button: driven
- A trainer spell row clicked in the Training tab: driven
- A trainer spell row clicked on the spellbook page: not driven: the tab row is driven; the page row needs its own step

## Reset

`/reload`: the chosen trainer lives only in the session (`addon/Tauracle/Features/Route/Service.lua` `Route:Train`). No saved data changes.

## Drive

Preconditions: Settings > Training and Talents "Spellbook training page" is on; Available Now holds a trainer spell (no "! " before it); a route step shows; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the tab: `/taur training`. Result: the "Tauracle" window on Training with "What can I train?", a Search box and an "Available Now (<n>)" section.
3. Search: `left_click` the Search box, `type` the first word of an Available Now spell, `key Escape`. Result: only rows holding that word stay (the filter lasts until the step 9 `/reload`).
4. Click a trainer spell: `left_click` on that Available Now row. Result: the Now tab's Alerts get `Tauracle: next step: Train at <trainer>.` or the `Train <spell>: ...` form (P5).
5. Read it: `/taur now`. Result: the Route step section shows the training stop.
6. Find the spellbook key: `/dump GetBindingKey("TOGGLESPELLBOOK")`. Result: chat prints the key.
7. Open the spellbook: `key <that key>`, then `left_click` the book-icon button beside the category tabs. Result: the "What can I train?" list covers the pages; spell icons not on a bar glow gold when the page is closed again.
8. Close it: `key Escape`. Result: the spellbook is gone.
9. Save the journal: `/reload`. Result: the UI reloads into the world and the chosen trainer is gone (Reset).
10. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind spellbook-training --last`. Result: `spellbook-training tab path=tab`.
11. **Proof.** Result: provisional, from source until a live drive: step 4's notice names a trainer and step 10 shows the tab path. Captures: screenshot, logs

## Gotchas

- Never right-click a spell row: it puts the spell, every rank, on the ignore list, a saved per-character write.
- Shift-click links the spell into the chat box; a Return after it sends that line to the open channel.
- Every Result here is read from source and unproven until a live drive.
