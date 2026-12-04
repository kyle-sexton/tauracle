# TAUR_Panic and TAUR_EatDrink

Two character macros combat setup keeps. TAUR_Panic drinks the strongest healing potion in the bags
(Shift: mana potion); TAUR_EatDrink eats the best food and drinks the best drink out of combat.
Tauracle rewrites both bodies out of combat as bags, health and mana change, and each button's icon
shows what a press would use.

## Parts

- **P1.** Panic icon: the healing potion it would drink, else the mana potion, else the coin (INV_Misc_Coin_02).
- **P2.** No potion: with neither potion in the bags, the Now tab shows a "Potions" section naming the potion to buy and a vendor.
- **P3.** EatDrink icon: the food it would eat, else the drink, else Renew at full health and mana.
- **P4.** EatDrink press: out of combat, eats only below 95% health and drinks only below 95% mana.
- **P5.** Rewrite: an edit is journalled as `combat-setup vitals edits=<n> ...`.

## Sub-features

none

## Entry points

- TAUR_EatDrink on main bar key 12, pressed by its key: driven
- TAUR_Panic on side mouse button 5: not driven: the computer-use tools cannot press mouse button 5
- Either macro clicked in the game's macro window (`/macro`): not driven: icon reading only, no press

## Reset

None: a press consumes the owner's items. `Data: none` in the hub.

## Drive

Preconditions: combat setup confirmed (both macros exist); bags hold one food or drink; health or mana below 95%; not in combat; the screen is in-world.

1. Check the screen: computer-use `screenshot` of Wow.exe. Result: the game world, not the login or character screen.
2. Read the icons: `/macro`, then `zoom` on TAUR_Panic and TAUR_EatDrink. Result: each icon is the item P1 and P3 name for the current bags.
3. Close the macro window: `key Escape`. Result: the window is gone.
4. Read the bags: `node .claude/skills/control-tauracle/cli/tauracle.mjs ask`. Result: a `Bags:` list naming the food or drink.
5. Find the key: `/dump GetBindingKey("ACTIONBUTTON12")`. Result: chat prints the key that presses main bar slot 12.
6. Gate the write: `node .claude/skills/control-tauracle/cli/tauracle.mjs allow --step panic-eatdrink-press-eatdrink --attended --yes`. Result: exit 0; exit 4 stops the drive.
7. Press TAUR_EatDrink: `key <the key from step 5>`. Result: the character sits and eats or drinks.
8. Save the journal: `/reload` after standing up. Result: the UI reloads into the world.
9. Read the rewrite: `node .claude/skills/control-tauracle/cli/tauracle.mjs journal --kind combat-setup`. Result: a `combat-setup vitals edits=<n>` line after the press.
10. Read the bags again: `node .claude/skills/control-tauracle/cli/tauracle.mjs ask`. Result: one fewer of the item eaten or drunk.
11. **Proof.** Result: the item the step 2 icon showed is the one step 10 shows consumed. Captures: screenshot, logs

## Gotchas

- Forever hides health out of combat; a value counts as full once it has held still 8 seconds, so a press right after a fight may do nothing.
- Never press TAUR_Panic to test it without a healing potion the owner can spare.
