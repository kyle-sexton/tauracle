import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { buildData } from "../tools/data.mjs";
import { createEngine } from "../tools/lua.mjs";
import { tempDir } from "./temp-dir.mjs";

const root = join(import.meta.dirname, "..");

export async function mobSource(t, npcs, options = {}) {
  const out = tempDir(t, "tauracle-mobsrc-");
  const store = join(out, "store");
  mkdirSync(store);
  writeFileSync(join(store, "zone.jsonl"), "");
  writeFileSync(join(store, "npc.jsonl"), npcs.map((r) => JSON.stringify(r)).join("\n"));
  await buildData({ storeDir: store, outRoot: out, ...options });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ["Begin.lua", "Mobs.lua"])
    await lua.doString(readFileSync(join(out, "Tauracle_Data", f), "utf8"));
  await lua.doString("__addon_ns = {}");
  for (const f of [
    "Core/Boot.lua",
    "Core/ClientApi/Base.lua",
    "Core/ClientApi/Frames.lua",
    "Sources/TauracleData/Adapter.lua",
  ]) {
    lua.global.set("__src", readFileSync(join(root, "addon/Tauracle", f), "utf8"));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  return lua;
}
