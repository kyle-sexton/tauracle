# Flight to the route step

When the route's current step is faster reached by air, the step frame names the flight
("Fly to X from <flight master>") and the arrow points at that flight master. Talking to the master
lets Tauracle pick the taxi gossip option and fly to the node the step names; holding Ctrl skips it.

## Parts

- **P1.** Travel line: the step frame and the Now tab show `First: Fly to <town> from <master>, <place>`.
- **P2.** Arrow: points at the flight master, labelled `Flight master · <n> yd`; a travel leg never reads `here`.
- **P3.** Gossip pick: at the master's gossip, Tauracle picks the taxi option (journal `auto taxi action=taxi`).
- **P4.** Node pick: on the flight map, Tauracle flies to the reachable node whose name holds the step's stop (journal `auto <node> action=fly`).
- **P5.** No path: with no known path to the stop, the travel line becomes `No flight taken: no path you know from this flight master goes to <place>`.
- **P6.** Flight record: on landing the journal holds `flight <to> expected=<n> from=<from> took=<n>`.

## Sub-features

none

## Entry points

- Talking to the flight master the travel line names, with Take the route's flight on: driven
- Holding Ctrl while talking to the master (skips the automation): not driven: needs a hold_key ctrl proven during the interact
- A flight master whose taxi map opens with no gossip: not driven: no such master identified on the route yet

## Reset

None: the flight moves the owner's live character and cannot be undone. `Data: none` in the hub.

## Drive

Preconditions: the Now tab's route step shows a `First: Fly to ...` line; the character knows the destination path and holds the fare; Settings > Automation "Take the route's flight (hold Ctrl to skip)" is on; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world with the step frame at the top center, not the login or character screen.
2. Read the leg: `/taur now` (Return, type, Return). Result: the Now tab's Route step section shows `First: Fly to <town> from <master>, <place>`.
3. Ask the owner to walk Turok beside the master, following the arrow, and wait for the reply. Result: the arrow label reads `Flight master · <n> yd` with `<n>` about 5 or less (melee range).
4. Gate the write: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step flight-to-step-take-flight --spend --attended --yes`. Result: exit 0; exit 4 stops the drive.
5. Target the master: `/tar <master>` with the name from step 2. Result: the target frame shows that name.
6. Talk to the master in melee range: `/run SetBinding("Y","INTERACTTARGET")` (reverts at logout), then `key y`. Result: the gossip or flight map flashes and the character takes off; the flight timer replaces the arrow.
7. Wait for landing: `screenshot` every 10 s. Result: the character stands at the destination and the arrow is back.
8. Save the journal: `/reload`. Result: the UI reloads into the world.
9. Read the picks: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind auto`. Result: the last lines hold `auto <node> action=fly`, `<node>` holding the step's town, after `auto taxi action=taxi` when gossip opened first.
10. Read the flight: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind flight --last`. Result: `flight <node> expected=<n> from=<master node> took=<n>`.
11. **Proof.** Result: the flight node in step 10 matches the `action=fly` node in step 9 and the town in step 2. Captures: screenshot, logs

## Gotchas

- Right-click on the master failed to open the flight map 3 times in a row from about 10 yd: interact needs melee range (orchestrator's drive, 2026-11-21).
- Town NPCs are crowded; a click can hit another player. Target with `/tar` first.
- Talking to any NPC also fires quest automation (accept and hand-in, `questAutomation`).
