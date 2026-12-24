import { readFileSync } from "node:fs";
import { join } from "node:path";

import { addonRoot, repoRoot } from "../tools/config.mjs";
import { readQuestData } from "../tools/route.mjs";

export const PORT_FILES = [
  "Core/Boot.lua",
  "Features/Route/Filter.lua",
  "Features/Route/Port.lua",
  "Features/Route/Walk.lua",
  "Features/Route/StopRules.lua",
];
export const XP_FILE = join(
  addonRoot,
  "Tauracle_QuestieDB/support/Forever/QuestXP/xpDB-classic.lua",
);

export async function loadAddon(lua, files, ns = "{}") {
  await lua.doString(`__addon_ns = ${ns}`);
  for (const f of files) {
    lua.global.set("__src", readFileSync(join(addonRoot, "Tauracle", f), "utf8"));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
}

export async function loadRoute(lua, source, into = "__route", field = "GeneratedRoute") {
  lua.global.set("__src", source);
  await lua.doString(
    `local s = {}; assert(load(__src, "@${field}"))("Tauracle_Route", s); ${into} = s.${field}; __src = nil`,
  );
}

export function questsById(faction) {
  const out = {};
  for (const rows of readQuestData(join(repoRoot, "data", "quests"), faction))
    for (const q of rows.quests ?? []) out[q.id] ??= q;
  return out;
}

export const classicXp = () =>
  Object.fromEntries(
    [...readFileSync(XP_FILE, "utf8").matchAll(/\[(\d+)\] = \{(\d+), (\d+)\}/g)].map((m) => [
      m[1],
      [Number(m[2]), Number(m[3])],
    ]),
  );
