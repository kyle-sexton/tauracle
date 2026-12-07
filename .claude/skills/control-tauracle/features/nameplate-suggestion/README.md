# Nameplate suggestion

When the route waits on a quest giver who may walk off or respawn and friendly nameplates are off, Tauracle
says once per character to turn them on, and never sets the option. Quest mobs a quest in the log needs
carry a small quest icon on their nameplate.

## Parts

- **P1.** Notice: `Tauracle: turn on friendly nameplates so the route sees quest givers who walk off or respawn (Options > Interface > Names > Friendly Nameplates, or the game's equivalent).`, once per character.
- **P2.** Journal: `route-nameplates hint` with `cvar=`.
- **P3.** Quest icon: with Settings > Questing "Quest icon on nameplates" on, an icon beside the nameplate of a mob a quest needs, outside instances.

## Sub-features

none

## Entry points

- A route step whose giver may be away, with friendly nameplates off: not driven: needs that step, and the hint shows once per character
- Enemy nameplates near a quest mob: driven

## Reset

None: the hint is recorded on the character and does not show again.

## Drive

Preconditions: a quest in the log that needs a mob in view; enemy nameplates on; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Find the icon: `zoom` on the quest mob's nameplate. Result: the quest icon (P3).
3. Save the journal: `/reload`. Result: the UI reloads into the world.
4. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind route-nameplates --last`. Result: the hint entry, if it has fired (P2).
5. **Proof.** Result: provisional, from source until a live drive: step 2 shows the icon on the mob the quest needs. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
