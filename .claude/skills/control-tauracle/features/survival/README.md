# Survival

Warnings that keep the character alive: the step frame names the nearest dangerous mob (an elite,
rare, boss or patrol a threat at the character's level) within 100 yards of the player or the step,
and when health drops below 20% (35% with "Warn earlier") an alert names what the bags and
spellbook hold for it. The Now tab's "Survival" section states both.

## Parts

- **P1.** Survival section: `Low-health alert below <20|35>% health.`, then `You have: <items and spells>` or "Nothing in your bags or spellbook for a low-health moment.", and `Dangerous mobs marked on this map: <n>`.
- **P2.** Danger warning: the step frame's line `Careful: <mob> (<elite|rare|patrol...>, lvl <n>) near`; journal `danger-near <mob> level=<n> uiMapId=<id> yards=<n>` when the mob named changes.
- **P3.** Danger pins: the guide data's dangerous mobs on the zone map, marked unverified on Forever; journal `danger-pins map:<id> count=<n>`.
- **P4.** Low-health alert: large red text `Low health: <n>%. You have: ...` near the top of the screen, a red edge glow and a sound, once per drop; journal `alert low-health`.
- **P5.** Hidden health: while the game hides health from Lua, only the glow shows, bound to health, with no text, sound, notice or entry; `alert-path secret` and `health-probe` entries say which path ran.

## Sub-features

none

## Entry points

- The Now tab's Survival section (`/taur now`): driven
- The step frame near a dangerous mob: driven
- The low-health alert: not driven: needs the live character below 20% health in a fight
- The drowning alert: not driven: needs the character under water until breath runs low

## Reset

None needed: the warnings write only Journal entries.

## Drive

Preconditions: Settings > Combat "Low-health alert", "Dangerous mobs on the map" and "Warn me near dangerous mobs" are on; the character stands within 100 yards of a mob the zone map marks as dangerous, or the route step does; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Read the section: `/taur now`. Result: a "Survival" section with P1's lines and a count of at least 1.
3. Read the step frame: `zoom` on the step frame at the top center. Result: a `Careful: <mob> (..., lvl <n>) near` line (P2).
4. Close the window: `key Escape`. Result: the window is gone.
5. Save the journal: `/reload`. Result: the UI reloads into the world.
6. Read the warning: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind danger-near --last`. Result: `danger-near <the mob of step 3> ... yards=<100 or less>`.
7. Read the health path: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind alert-path`. Result: `alert-path compare` or `alert-path secret`, the path a low-health alert would take.
8. **Proof.** Result: provisional, from source until a live drive: the mob named on the step frame in step 3 is the one step 6 journals. Captures: screenshot, logs

## Gotchas

- Never take the character into a fight to see the low-health alert.
- Where the game hides health (P5), a low-health drop shows only the glow; read `alert-path` before expecting the text.
- Every Result here is read from source and unproven until a live drive.
