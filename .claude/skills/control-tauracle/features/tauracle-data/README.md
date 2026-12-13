# Tauracle_Data

The generated data addon `addon/Tauracle_Data/` (git-ignored), written by `node tools/data.mjs` from the
vetted Forever store and linked by `node tools/link.mjs`. It sets the `TauracleData` global, one domain per data
file `Tauracle_Data.toc` lists; Tauracle reads it through `Sources/TauracleData/Adapter.lua`.

## Parts

- **P1.** Boot line: the boot trace records `Tauracle_Data kb=<memory> ms=<load time>`, or `missing:Tauracle_Data`.
- **P2.** Zones: map and route zone names resolve through it.

## Sub-features

none

## Entry points

- Login or `/reload` (the boot trace): driven
- `node tools/data.mjs`: not driven: an out-of-game build step

## Reset

None needed: the drive reads only.

## Drive

Preconditions: `addon/Tauracle_Data/` built and linked; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Save the journal: `/reload`. Result: the UI reloads into the world.
3. Read it back: `node tools/journal.mjs --character Turok --boot`. Result: the P1 line.
4. **Proof.** Result: provisional, from source until a live drive: step 3 shows `Tauracle_Data kb=` with a load time, not `missing:`. Captures: logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
