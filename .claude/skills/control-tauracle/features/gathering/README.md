# Gathering

The Gathering tab names each gathering profession's skill and how many nodes of each kind the map
pins show on the player's map. Herb, ore, chest and fishing spots for trained professions are pinned
on the zone map and the minimap; with "Only near my route" on, the zone map keeps only the nodes
within 300 yards of the current and next route steps or the player.

## Parts

- **P1.** Professions: `Mining <n>` or `Mining: not trained`, the same for Herbalism and Fishing.
- **P2.** Counts: an `On <map>` section with `<profession> nodes: <n>` per trained profession and `Chests: <n>`, counting every node on the map.
- **P3.** Zone-map pins: one pin per spot, its tooltip the resource and `Requires <profession> (<n>)` in its skill-up color; near the route only while "Only near my route" is on.
- **P4.** Minimap pins: the pins within 400 yards on the minimap.
- **P5.** Journal: a `gather-pins map:<uiMapId>` entry with `count=<n> world=<n> minimap=<n>` on each redraw, at most once a minute while walking.

## Sub-features

none

## Entry points

- `/taur gathering` typed in chat: driven
- The zone map's gathering pins (the world map key): driven
- The minimap's gathering pins: not driven: needs a node within 400 yards and a zoom to read the minimap
- Clicking the Gathering tab in the tab row: not driven: `/taur gathering` reaches the same tab by name

## Reset

None needed: reading the tab and the map changes no data.

## Drive

Preconditions: Mining or Herbalism is trained; Settings > Gathering "Gathering pins", "Gathering pins on the world map" and "Only near my route" are on; a route step shows; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the tab: `/taur gathering`. Result: the Gathering tab with "Professions" (P1) and `On <map>` (P2).
3. Find the map key: `/dump GetBindingKey("TOGGLEWORLDMAP")`. Result: chat prints the key.
4. Open the zone map: `key <that key>`. Result: the player's zone with gathering pins near the route and the player only.
5. Read a pin: `hover` on one gathering pin. Result: a tooltip with the resource and `Requires <profession> (<n>)`.
6. Close the map: `key Escape`. Result: the map is gone.
7. Save the journal: `/reload`. Result: the UI reloads into the world.
8. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind gather-pins --last`. Result: `gather-pins map:<uiMapId> count=<n> minimap=<n> uiMapId=<uiMapId> world=<n>`.
9. **Proof.** Result: provisional, from source until a live drive: the pins counted on the step 4 map equal step 8's `world=`. Captures: screenshot, logs

## Gotchas

- The tab's `On <map>` counts every node on the map; the zone map shows only those near the route. Compare the map with `world=`, never with the tab.
- Every Result here is read from source and unproven until a live drive.
