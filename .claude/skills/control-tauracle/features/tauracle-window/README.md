# The Tauracle window

The one Tauracle window: a movable frame titled "Tauracle" with a tab row (Now, Training, Gear,
Quests, Gathering, Log, Tools, Settings). Every `/taur` command answers in it, on the tab that
command belongs to. This feature opens it and visits the Now, Training, Settings and Tools tabs.

## Parts

- **P1.** Open: a bare `/taur` toggles the window, on the last tab shown (Now at first).
- **P2.** Now: the Route step section, then Next steps, Alerts and Potions when they apply.
- **P3.** Training: the "What can I train?" search box and the spell groups, then the Talent plan.
- **P4.** Settings: the embedded options menu.
- **P5.** Tools: the Commands buttons and the Sources section, one line per source with its state.
- **P6.** Close: Escape closes the window.

## Sub-features

none

## Entry points

- `/taur` and `/taur <tab>` typed in chat: driven
- The minimap button: not driven: its place is the dragged angle, no stable handle yet
- The key binding "Open or close the Tauracle window": not driven: no key is known bound on this account
- Clicking a tab in the tab row: not driven: `/taur <tab>` reaches the same tab by name

## Reset

None needed: opening tabs changes no data.

## Drive

Preconditions: the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the window: `/taur` (Return, type, Return). Result: a window titled "Tauracle" with the tab row Now, Training, Gear, Quests, Gathering, Log, Tools, Settings.
3. Show Now: `/taur now`. Result: a "Route step" section with the current step, or "No route step for this character now.", or "The route is loading.".
4. Show Training: `/taur training`. Result: a "What can I train?" section with a Search box, then spell groups or "Nothing left to train.".
5. Show Settings: `/taur settings`. Result: the options menu with groups such as Automation.
6. Show Tools: `/taur tools`. Result: a "Commands" section with buttons Check gear, Preview bar layout, Route preview and others, then a "Sources" section with `<source>: <status>` lines.
7. Close it: `key Escape`. Result: the window is gone.
8. **Proof.** Result: steps 3 to 6 each showed their tab's heading in the "Tauracle" window. Captures: screenshot

## Gotchas

- A chat line typed without its leading `/` is sent to the open chat channel. Check the typed text starts with `/`.
- The Tools tab's Rerun setup, Set up combat again, Undo last setup and Clear shared spots buttons change data; this feature clicks none of them.
