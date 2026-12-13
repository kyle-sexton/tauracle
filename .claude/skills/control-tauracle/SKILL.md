---
name: control-tauracle
description: Control skill for Tauracle, the World of Warcraft (Forever, client 1.60.1) addon in addon/Tauracle, driven in the owner's running game client with computer use and read back through the Node Journal readers. Read by /app-control:drive; holds launch, ready, capture, cleanup, mask and the feature index.
---

# control-tauracle

App: Tauracle, the in-game addon built from `addon/Tauracle/` (plus the generated data addons
`addon/Tauracle_Data` and `addon/Tauracle_Route<Faction>`), junction-linked into `<wowRoot>/Interface/AddOns` by `node tools/link.mjs`, `<wowRoot>`
being the game folder `wowRoot` names in `tauracle.config.json`. Character: Turok, a Tauren Druid, Horde, on a live shared realm.

Driving tool: computer use (`mcp__computer-use__*`: screenshot, zoom, key, type, hold_key,
left_click, right_click, left_click_drag, scroll) on the app `Wow.exe` (request_access name
`Wow.exe`; "World of Warcraft" does not resolve), plus `cli/tauracle.mjs` for every read-back and
every write gate.

Attended runs only.

Integrated apps: none.

Driving conventions:

- Start from the baseline: confirm the screen is in-world, then run each feature's `## Reset`
  before its first step. There is no empty-data launch: the live character is the only state.
- Name a control by its on-screen label or a `/taur` command, never a screen coordinate, unless the
  game shows nothing else; take the coordinate from a fresh screenshot.
- Write literal commands: the exact chat line, key or `cli/` command the run types.
- A chat command is three actions: `key Return`, `type "/<command>"`, `key Return`.
- Every in-game step that spends, consumes, sends or moves the character runs `cli/tauracle.mjs
  allow --step <id> ...` first and acts only on exit 0. Report every such action taken.

## Launch

Attended only: the owner launches `<wowRoot>/Wow.exe` (`wowRoot` in `tauracle.config.json`)
through Battle.net and logs in. No agent launches the game, types credentials, logs out or closes
it. Addon changes load with `/reload` in chat; a change that adds files to `Tauracle.toc` needs a
full client restart by the owner.

Data: none: the owner's live character on a shared realm cannot start empty.
Side by side: no: one account, one signed-in client.

## Ready

`node .claude/skills/control-tauracle/cli/tauracle.mjs ready`

It exits non-zero unless Wow.exe is running, `node tools/link.mjs --check` exits 0 and Turok's
`Tauracle.lua` save exists. Port: not exposed (no port). Credentials: not exposed (the owner's
Battle.net sign-in). Build: not exposed. In-world: not exposed to the CLI; step 1 of every feature
checks it by screenshot. Telemetry: the Journal (`cli/tauracle.mjs journal`, saved on `/reload`)
and the chat log `<wowRoot>/Logs/WoWChatLog.txt` (`node tools/watch.mjs`).

## Capture

| Kind | Tool |
|---|---|
| screenshot | computer-use `screenshot` and `zoom` of Wow.exe (seen in session, not saved); the game's screenshot key `PRINTSCREEN` writes `<wowRoot>/Screenshots/WoWScrnShot_<date>_<time>.jpg` (provisional) |
| logs | `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --json` after `/reload` |
| trace, cpu, heap, threads, aria, video, animation | none |

## Cleanup

The run starts no process. Close what it opened. Escape does not close a Tauracle dialog: close each
dialog the run opened with its own button ("Close" or "Not now"; the setup wizard as its feature README
says). Leave an offer that appeared on its own for the owner and say so in the report, because "Not now"
can save a decline. Then `key Escape` until no Tauracle window or game menu is open. Never close the game
or log out.

## Mask

- character name | \bTurok\b
- player names in chat | \[[A-Z][a-z]{1,11}(-[A-Za-z']+)?\]

values: config.character

No capture tool applies these masks or writes a text sidecar, so every capture is local evidence,
never publishable.

## Gotchas

- Check the screen before any key or type: the game must be frontmost and in-world. On the login or
  character screen, stop and hand to the owner; keys sent there can land in the password field.
  After a focus loss the client was once found at the login screen.
- Focus can drop to the Windows desktop shell mid-run; `open_application` does not refocus the game,
  a `left_click` on the game window does (with a click grant for File Explorer). Start every batch by
  confirming Wow.exe is frontmost.
- The owner does all character movement (issue #36). When a step needs Turok somewhere else, ask the
  owner in chat to walk there and wait for the reply; do not press the movement or turn keys (`w`,
  `a`/`d`, `q`/`e`, the arrow keys). `left_click_drag` turns the camera, not the character. Mouse wheel
  up zooms the camera in, down zooms out. Read a binding with `/dump GetBindingAction("<KEY>")`.
- INTERACTTARGET is unbound and the `autointeract` CVar is 0; interacting needs melee range. To talk
  to an NPC: `/run SetBinding("Y","INTERACTTARGET")` (no SaveBindings, so it reverts at logout),
  `/tar <NPC>`, ask the owner to walk Turok beside the NPC, then key `y`. Right-clicking the model
  missed three times; this opened Devrak's flight on the first try.
- A key or click is refused while Claude's own window has focus; click the game world first. Text
  typed before that stays in the chat box, so check the box before pressing Return again.
- The computer-use key tool rejects `pause`, `f13` and system combos such as `alt+F12`.
- `/tar <NPC name>` targets an NPC by name; town NPCs are crowded and a click often hits a player.
- Tauracle's arrow at the top center reads `<step> · <n> yd`, then `<step> · here` on arrival at the
  step. On a travel leg it names the leg instead (`Flight master · <n> yd`) and never reads `here`
  (`Arrow.Label` in `addon/Tauracle/Display/Arrow.lua`). It is the best feedback on how far Turok is
  from the target.
- A chat line typed without its leading `/` goes to the open chat channel: an unallowlisted send.
- Talking to an NPC also fires quest automation (accept, hand in, reward) while "Accept and hand in
  quests" is on (`addon/Tauracle/Features/Automation/Service.lua`).
- The Journal reaches disk only on `/reload` or logout; read it after `/reload`.
- Two Wow.exe processes may be listed; Ready reports both pids and does not pick one.

## Features

- Flight to the route step | features/flight-to-step/README.md | entry points: 3 | sources: addon/Tauracle/Features/Automation/Route.lua, addon/Tauracle/Features/Travel/Flights.lua, addon/Tauracle/Features/Route/Service.lua, addon/Tauracle/Display/Arrow.lua, addon/Tauracle/Display/RouteLine.lua, addon/Tauracle/Display/FlightTimer.lua, addon/Tauracle/Core/ClientApi/Travel.lua, addon/Tauracle/Core/ClientApi/Automation.lua
- The Tauracle window | features/tauracle-window/README.md | entry points: 4 | sources: addon/Tauracle/Features/Window/*.lua, addon/Tauracle/Display/Window.lua, addon/Tauracle/Display/MinimapButton.lua, addon/Tauracle/Core/Bootstrap.lua
- Bar layout preview | features/bar-layout-preview/README.md | entry points: 2 | sources: addon/Tauracle/Features/BarLayout/*.lua, data/research/bar-roles.json, data/research/shared-macros.json
- TAUR_Panic and TAUR_EatDrink | features/panic-eatdrink/README.md | entry points: 3 | sources: addon/Tauracle/Features/CombatSetup/*.lua, data/research/shared-macros.json
- Journal readback | features/journal-readback/README.md | entry points: 3 | sources: addon/Tauracle/Kernel/*.lua, addon/Tauracle/Core/Boot.lua, tools/journal.mjs, tools/ask.mjs
- Training | features/training/README.md | entry points: 4 | sources: addon/Tauracle/Features/Training/*.lua, addon/Tauracle/Display/SpellbookTraining.lua, addon/Tauracle/Display/Window.lua, addon/Tauracle/Features/Route/Service.lua, addon/Tauracle/Features/Route/Port.lua
- Gear | features/gear/README.md | entry points: 4 | sources: addon/Tauracle/Features/Gear/*.lua, addon/Tauracle/Features/Window/Models.lua
- Quests | features/quests/README.md | entry points: 5 | sources: addon/Tauracle/Features/Quests/Service.lua, addon/Tauracle/Features/Quests/Rules.lua, addon/Tauracle/Features/Quests/Options.lua, addon/Tauracle/Core/ClientApi/Automation.lua, addon/Tauracle/Display/Dialog.lua
- Gathering | features/gathering/README.md | entry points: 4 | sources: addon/Tauracle/Features/Gathering/*.lua, addon/Tauracle/Display/MapPins.lua
- Talents | features/talents/README.md | entry points: 4 | sources: addon/Tauracle/Features/Talents/*.lua
- Route choices | features/route-choices/README.md | entry points: 3 | sources: addon/Tauracle/Features/Route/Choices.lua, addon/Tauracle/Display/RouteLine.lua, addon/Tauracle/Core/Bootstrap.lua
- Survival | features/survival/README.md | entry points: 4 | sources: addon/Tauracle/Features/Survival/*.lua, addon/Tauracle/Display/Alert.lua, addon/Tauracle/Display/RouteLine.lua
- Setup wizard | features/onboarding-wizard/README.md | entry points: 4 | sources: addon/Tauracle/Features/Onboarding/*.lua, addon/Tauracle/Features/Options/Service.lua, addon/Tauracle/Kernel/Plan.lua
- Combat setup | features/combat-setup/README.md | entry points: 4 | sources: addon/Tauracle/Features/CombatSetup/*.lua, addon/Tauracle/Features/Options/Service.lua
- Play modes | features/play-modes/README.md | entry points: 3 | sources: addon/Tauracle/Features/Context/*.lua, addon/Tauracle/Core/ClientApi/Group.lua
- Quest item bar | features/quest-item-bar/README.md | entry points: 3 | sources: addon/Tauracle/Features/Automation/Helpers.lua, addon/Tauracle/Features/Automation/Options.lua
- Side-bar items | features/side-bar-items/README.md | entry points: 2 | sources: addon/Tauracle/Features/BarLayout/*.lua, data/research/bar-roles.json
- Nameplate suggestion | features/nameplate-suggestion/README.md | entry points: 2 | sources: addon/Tauracle/Features/Route/Service.lua, addon/Tauracle/Features/Quests/Nameplates.lua
- Tauracle_Data | features/tauracle-data/README.md | entry points: 2 | sources: tools/data.mjs, addon/Tauracle/Sources/TauracleData/*.lua, addon/Tauracle/Core/Boot.lua
- Automation | features/automation/README.md | entry points: 4 | sources: addon/Tauracle/Features/Automation/*.lua, addon/Tauracle/Core/ClientApi/Automation.lua
- Leveling tracker | features/leveling/README.md | entry points: 2 | sources: addon/Tauracle/Features/Leveling/*.lua
- Game settings | features/settings/README.md | entry points: 3 | sources: addon/Tauracle/Features/Settings/*.lua
