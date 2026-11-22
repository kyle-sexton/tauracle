# Talents

The plan's talent build: a "Tauracle talent plan" panel beside the talent window and a "Talent
plan" section in the Training tab, the next point marked `> `. With "Spend talent points" on One
click, a Spend button there spends exactly the plan's next points; Automatic spends each new point
as it arrives; Off spends nothing.

## Parts

- **P1.** Panel: "Tauracle talent plan" beside the talent window, lines `<level> <talent> <rank> (<tree>)`, the next one marked `> `; "No talent plan for this spec yet." without one.
- **P2.** Tab section: "Talent plan" in the Training tab under `<n> unspent talent point[s].` or "No unspent talent points; > is the first plan step your talents lack.".
- **P3.** Spend button (One click, a point unspent): `Spend <n> point[s]: <talent> <rank>, ...` on the panel, the Training tab and a Now tab "Talent points" section.
- **P4.** Spend: notice `Tauracle: spent: <talent> <rank>, ...`; a talent the game will not take yet stops it with `Tauracle: the plan's next talent, ... was not spent: <why>. Spend it yourself.`.
- **P5.** Refused: in combat, with Ctrl held, or with points placed by hand and not learned, nothing is spent.
- **P6.** Journal: one `talent-spend <click|auto>` entry per attempt with `points= names= result=`.

## Sub-features

none

## Entry points

- The talent window's Tauracle panel and its Spend button (One click): driven
- `/taur talents` typed in chat (the Training tab's Talent plan): driven
- Automatic spending as a point arrives: not driven: needs a level-up during the run, and switching to it is a Settings write
- Off: not driven: switching to it is a Settings write

## Reset

None: a learned talent point cannot be taken back without a paid respec at a class trainer. `Data: none` in the hub.

## Drive

Preconditions: Settings > Training and Talents "Spend talent points (hold Ctrl to skip)" is One click; at least one talent point is unspent; the plan names the next point; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Read the plan: `/taur talents`. Result: the Training tab's "Talent plan" section with `<n> unspent talent point[s].` and a `Spend <n> point[s]: ...` button.
3. Find the talent key: `/dump GetBindingKey("TOGGLETALENTS")`. Result: chat prints the key.
4. Open the talent window: `key <that key>`. Result: the "Tauracle talent plan" panel beside it with the same `> ` line and Spend button.
5. Gate the write: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step talents-spend-click --attended --yes`. Result: exit 0; exit 4 stops the drive.
6. Spend: `left_click` on the panel's `Spend <n> point[s]: ...`. Result: the P4 notice and the `> ` mark moves to the next plan step.
7. Close it: `key Escape`. Result: the talent window and the panel are gone.
8. Save the journal: `/reload`. Result: the UI reloads into the world.
9. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind talent-spend --last`. Result: `talent-spend click ... result=spent spent=<the button's names>`, or `result=partial` with `why=`.
10. **Proof.** Result: provisional, from source until a live drive: the talents step 9 names are the ones step 2's button named. Captures: screenshot, logs

## Gotchas

- At level 24 every point may already be spent: then no Spend button shows. That is a missing precondition, not a step to change.
- Every Result here is read from source and unproven until a live drive.
