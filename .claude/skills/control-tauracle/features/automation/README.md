# Automation

The automations the player approved, each a Settings switch held off with Ctrl: accept and hand in quests,
take the route's flight, set the hearth where the route says, pick the route's gossip options, sell junk
at merchants, and the TAUR_Target macro. Each acting call goes through `Core/ClientApi/Automation.lua`.

## Parts

- **P1.** Switches: Settings > Automation lists each with `(hold Ctrl to skip)`.
- **P2.** Ctrl: holding Ctrl skips the automation, and quest automation stays off until the quest and gossip windows close.
- **P3.** Journal: an `auto <subject>` entry with `action=` per automated action; `route-fly` for the route's flight; `helper target-macro` when TAUR_Target is written.

## Sub-features

- Flight to the route step: features/flight-to-step/README.md
- Quests: features/quests/README.md
- Quest item bar: features/quest-item-bar/README.md

## Entry points

- Settings > Automation, read: driven
- Talking to a quest NPC: not driven here: the quests feature owns it
- A flight master on the route step: not driven here: the flight-to-step feature owns it
- A merchant with junk in the bags: not driven: selling spends items

## Reset

None needed: the drive reads only.

## Drive

Preconditions: the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the settings: `/taur settings`. Result: the Automation group with P1 switches.
3. Close it: `key Escape`. Result: the window is gone.
4. Save the journal: `/reload`. Result: the UI reloads into the world.
5. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind auto --last`. Result: the last automated action, if any (P3).
6. **Proof.** Result: provisional, from source until a live drive: every switch step 2 shows names Ctrl. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
