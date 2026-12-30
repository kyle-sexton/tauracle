import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

export const repoRoot = join(import.meta.dirname, "..");
export const addonRoot = join(repoRoot, "addon");
export const defaultStoreDir = join(repoRoot, "data", "forever", "store");
export const configPath = join(repoRoot, "tauracle.config.json");

export const localConfig = (path = configPath) =>
  existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : {};

export function loadConfig() {
  if (!existsSync(configPath)) {
    throw new Error(`missing ${configPath}: copy tauracle.config.example.json and set wowRoot`);
  }
  const config = JSON.parse(readFileSync(configPath, "utf8"));
  if (
    typeof config.wowRoot !== "string" ||
    !existsSync(join(config.wowRoot, "Interface", "AddOns"))
  ) {
    throw new Error(`wowRoot in ${configPath} must be the game folder that holds Interface/AddOns`);
  }
  return config;
}

export function tocInterface(path = join(addonRoot, "Tauracle", "Tauracle.toc")) {
  const m = /^## Interface: (\d+(?:, *\d+)*)\r?$/m.exec(readFileSync(path, "utf8"));
  if (!m) throw new Error(`no ## Interface line in ${path}`);
  return Math.max(...m[1].split(",").map(Number));
}

function checkKnobValue({ at, key, value, defaults, extra, known }) {
  if (Object.hasOwn(extra, key)) {
    if (value != null && typeof value !== extra[key])
      throw new Error(`${at} must be a ${extra[key]}, not ${JSON.stringify(value)}`);
    return;
  }
  if (!Object.hasOwn(defaults, key)) {
    throw new Error(`${at} is not a setting (${known.join(", ")})`);
  }
  const expected = typeof defaults[key];
  const validNumber = expected !== "number" || (Number.isFinite(value) && value >= 0);
  if (typeof value !== expected || !validNumber) {
    throw new Error(
      `${at} must be a ${expected === "number" ? "number 0 or more" : expected}, not ${JSON.stringify(value)}`,
    );
  }
}

export function checkKnobs(name, section, defaults, extra = {}) {
  if (section == null) return {};
  if (typeof section !== "object" || Array.isArray(section))
    throw new Error(`${name} in tauracle.config.json must be an object`);
  const known = [...Object.keys(defaults), ...Object.keys(extra)];
  for (const [key, value] of Object.entries(section)) {
    checkKnobValue({
      at: `${name}.${key} in tauracle.config.json`,
      key,
      value,
      defaults,
      extra,
      known,
    });
  }
  return section;
}

export function isGameRunning() {
  if (process.platform !== "win32") return false;
  const out = execFileSync("tasklist", ["/FI", "IMAGENAME eq Wow.exe", "/NH"], {
    encoding: "utf8",
  });
  return /^Wow\.exe\s/im.test(out);
}

export function refuseWhileGameRuns(action) {
  if (isGameRunning())
    throw new Error(`close the game before you ${action}: it rewrites these files on logout`);
}
