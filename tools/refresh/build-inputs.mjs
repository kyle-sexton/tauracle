import { cpSync, existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const BUILD_INPUTS = [
  "node_modules",
  "addon/Tauracle/Vendor",
  "data/quests",
  "data/live/research",
  "data/forever/store",
  "data/forever/out",
  "data/forever/state",
  "data/web-cache/.raw/wago.tools",
  ".work/questie-dump-reference",
];

export function copyBuildInputs(worktree, repo) {
  const addons = readdirSync(join(repo, "addon"))
    .filter((d) => d.startsWith("Tauracle_"))
    .map((d) => `addon/${d}`);
  for (const p of [...BUILD_INPUTS, ...addons])
    if (existsSync(join(repo, p)))
      cpSync(join(repo, p), join(worktree, p), { recursive: true, dereference: true });
  const config = join(repo, "tauracle.config.json");
  if (existsSync(config))
    writeFileSync(
      join(worktree, "tauracle.config.json"),
      JSON.stringify({ wowRoot: JSON.parse(readFileSync(config, "utf8")).wowRoot }),
    );
}
