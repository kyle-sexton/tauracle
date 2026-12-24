import { CLASS_IDS } from "./forever/extract/whatstraining.mjs";

export const RACES = [
  [1, "Human", "Alliance", "Human"],
  [2, "Orc", "Horde", "Orc"],
  [4, "Dwarf", "Alliance", "Dwarf"],
  [8, "NightElf", "Alliance", "NightElf"],
  [16, "Undead", "Horde", "Scourge"],
  [32, "Tauren", "Horde", "Tauren"],
  [64, "Gnome", "Alliance", "Gnome"],
  [128, "Troll", "Horde", "Troll"],
  [2 ** 32, "Skyborne", "Alliance", "Skyborne"],
  [2 ** 33, "Skyborne", "Horde", "Skyborne"],
];

export const hasBit = (mask, bit) => Math.floor((mask ?? 0) / bit) % 2 === 1;

export const factionRaces = (faction) =>
  RACES.filter(([, , f]) => f === faction).reduce((mask, [bit]) => mask + bit, 0);

export function raceClasses(quests, faction) {
  return RACES.filter(([, , f]) => f === faction).flatMap(([bit, , , race]) => {
    const own = quests.filter((q) => q.races === bit);
    return Object.entries(CLASS_IDS)
      .filter(([, id]) => own.some((q) => hasBit(q.classes, 2 ** (id - 1))))
      .map(([cls]) => [race, cls]);
  });
}
