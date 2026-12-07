# Leveling tracker

Records, per level, the time played, the deaths and the experience by source (quests, kills, other), and
shows the current level and the three before it in the Now tab's "Leveling" section. Settings > Route
"Leveling tracker" turns it off.

## Parts

- **P1.** Now tab: "Leveling" with `Level <n> so far ...` and up to three earlier levels; `no experience yet this level` before any.
- **P2.** Journal: a `level-up level:<n>` entry when a level is reached.

## Sub-features

none

## Entry points

- The Now tab: driven
- A level-up: not driven: needs one during the run

## Reset

None needed: the drive reads only.

## Drive

Preconditions: "Leveling tracker" on; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the Now tab: `/taur now`. Result: the "Leveling" section (P1).
3. Save the journal: `/reload`. Result: the UI reloads into the world.
4. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind level-up --last`. Result: the last level reached, if one was recorded (P2).
5. **Proof.** Result: provisional, from source until a live drive: step 2's current level is the character's level. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
