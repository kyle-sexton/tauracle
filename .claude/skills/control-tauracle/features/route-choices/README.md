# Route choices

The player's own say over the route, in the Now tab's "This step" section: skip the current step,
leave its zone out of the route, or keep a note on it. "Set aside on the route" lists what was set
aside, with the buttons that take it back.

## Parts

- **P1.** This step: hints, `Your note: <note>`, a Note box with "Save note", "Skip this step" and `Leave out <zone>`.
- **P2.** Skip: the route moves past the step; `<n> step[s] skipped.` and "Unskip all".
- **P3.** Leave out: the zone's steps leave the route; `Left out: <zone>` and `Include <zone>`.
- **P4.** Note: shown as `Your note: <note>` here and in Next steps; saving an empty box removes it.
- **P5.** Journal: `route-skip`, `route-unskip all count=<n>`, `route-exclude map:<id>`, `route-include map:<id>`, `route-note`.

## Sub-features

none

## Entry points

- The Now tab's buttons and Note box: driven
- `/taur route skip | unskip | exclude | include <uiMapId>` and `/taur note <text>` in chat: not driven: the buttons run these commands
- The step frame's hover panel "Skip step": not driven: needs a hover proven on the step frame

## Reset

Steps 9 to 14 take back the run's own choices. "Unskip all" clears every skip, so the drive needs no skip before it.

## Drive

Preconditions: the Now tab shows a route step and no "Set aside on the route" section; the step has no note; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open Now: `/taur now`. Result: "Route step", then "This step" with P1's controls.
3. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-save-note --attended --yes`. Result: exit 0; exit 4 stops the drive.
4. Note: `left_click` the Note box, `type "QA note"`, `left_click` "Save note". Result: `Your note: QA note`.
5. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-skip-step --attended --yes`. Result: exit 0; exit 4 goes to step 13.
6. Skip: `left_click` "Skip this step". Result: the next step shows; `1 step skipped.`.
7. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-leave-out-zone --attended --yes`. Result: exit 0; exit 4 goes to step 11.
8. Leave out: `left_click` `Leave out <zone>`. Result: `Left out: <zone>` and `Include <zone>`.
9. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-include-zone --attended --yes`. Result: exit 0.
10. Include: `left_click` `Include <zone>`. Result: the `Left out` line is gone.
11. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-unskip --attended --yes`. Result: exit 0.
12. Unskip: `left_click` "Unskip all". Result: step 2's step with `Your note: QA note`.
13. Gate: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step route-choices-remove-note --attended --yes`. Result: exit 0.
14. Remove the note: empty the Note box, `left_click` "Save note". Result: no `Your note:` line.
15. Save the journal: `/reload`. Result: the UI reloads into the world.
16. Read notes: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind route-note`. Result: last two lines `route-note <key> step=<id> text=QA note`, then `route-note <key> step=<id>`.
17. Read the unskip: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind route-unskip --last`. Result: `route-unskip all count=1`.
18. **Proof.** Result: provisional, from source until a live drive: the Now tab is as step 2 showed it; steps 16 and 17 hold the run's choices. Captures: screenshot, logs

## Gotchas

- Escape in the Note box only clears focus.
- Every Result here is read from source and unproven until a live drive.
