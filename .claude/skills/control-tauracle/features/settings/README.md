# Game settings

Display switches: "Game settings from the plan" sets the game settings (CVars) the plan recommends, out
of combat; "One pin per place" merges map pins at one spot; "Chat notices" also prints notices in chat;
"Write the game's chat log" turns on `Logs/WoWChatLog.txt` at login.

## Parts

- **P1.** Settings > Display lists the four switches.
- **P2.** Journal: `settings <reason>` with `changed=<count>` when plan settings are applied; `chat-log login` with `on=`.

## Sub-features

none

## Entry points

- Settings > Display, read: driven
- Login or `/reload` (plan settings and chat log): driven
- Turning a switch: not driven: a Settings write

## Reset

None needed: the drive reads only.

## Drive

Preconditions: the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open the settings: `/taur settings`. Result: the Display group (P1).
3. Close it: `key Escape`. Result: the window is gone.
4. Save the journal: `/reload`. Result: the UI reloads into the world.
5. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind chat-log --last`. Result: `chat-log login on=true` while the switch is on (P2).
6. **Proof.** Result: provisional, from source until a live drive: step 5 matches the switch step 2 shows. Captures: screenshot, logs

## Gotchas

- Every Result here is read from source and unproven until a live drive.
