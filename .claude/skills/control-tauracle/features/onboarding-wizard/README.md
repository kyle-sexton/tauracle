# Setup wizard

The "Tauracle setup" dialog that asks the leveling goal, the spec, and each option group's switches
preset to the goal's recommendations. It opens at login until a character finishes it, and again
from Rerun setup. With the account already set up, "Keep my current settings" is ticked and only
Your goal, Your spec and Combat setup are steps.

## Parts

- **P1.** Steps: `Step <n> of <count>: <title>` (Your goal, Your spec, then each group's title), an intro line, Back, Skip and Next (Finish on the last step).
- **P2.** Goal: a Goal dropdown, Level fast, Level fast, safely or Complete everything.
- **P3.** Spec: `Class: <class>`, `Talent points: <tab> <n>, ...`, a Spec dropdown preselected from the spent points, and "Keep my current settings" when the account has settings.
- **P4.** Groups: each switch with its description and `(recommended: on|off)` when changed from the goal's value.
- **P5.** Skip: keeps that step's values as they were and moves on; Skip on the last step finishes.
- **P6.** Finish: saves the spec and goal and each changed value; journal `wizard <CLASS> ... written=<n> skipped=<steps> kept=<groups> done=true`.
- **P7.** Rerun: Rerun setup marks the setup not done (journal `options setup setup=again`) and opens the wizard.

## Sub-features

none

## Entry points

- Tools tab button "Rerun setup": driven
- `/taur setup` typed in chat: not driven: the button runs this command
- Settings tab action "Rerun setup": not driven: the Tools button reaches the same call
- The wizard at first login: not driven: needs a character that has not finished setup

## Reset

None: Rerun marks the setup not done until the wizard finishes, so a run that stops midway reopens it at every login. Finish it by Skip on every step (steps 6 to 9), which keeps every value. `Data: none` in the hub.

## Drive

Preconditions: the setup is finished for this character (journal `load` shows `wizardDone=true`); not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Open Tools: `/taur tools`. Result: the Tools tab with a "Rerun setup" button.
3. Gate the rerun: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step onboarding-wizard-rerun-setup --attended --yes`. Result: exit 0; exit 4 stops the drive.
4. Rerun: `left_click` on "Rerun setup". Result: the "Tauracle setup" dialog at `Step 1 of 3: Your goal` with the Goal dropdown.
5. Gate the finish: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step onboarding-wizard-skip-to-finish --attended --yes`. Result: exit 0; on exit 4 tell the owner the wizard stays open until finished.
6. Skip the goal: `left_click` "Skip". Result: `Step 2 of 3: Your spec` with `Class:`, `Talent points:` and "Keep my current settings" ticked.
7. Skip the spec: `left_click` "Skip". Result: `Step 3 of 3: Combat setup` and the Next button reads "Finish".
8. Skip Combat setup: `left_click` "Skip". Result: the dialog closes; a "Set up your combat buttons?" confirm may follow (finishing redraws every slice): `left_click` "Not now" on it.
9. Save the journal: `/reload`. Result: the UI reloads into the world with no wizard.
10. Read it back: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind wizard --last`. Result: `wizard DRUID ... skipped=goal,spec,Combat ... written=0`.
11. **Proof.** Result: provisional, from source until a live drive: step 10 shows a finished setup that wrote no value, and step 9 opened no wizard. Captures: screenshot, logs

## Gotchas

- The wizard has no close button and Escape does not close it; only finishing does.
- Click Skip, never Next: Next saves the shown values, which for a group step are the goal's recommendations.
- Every Result here is read from source and unproven until a live drive.
