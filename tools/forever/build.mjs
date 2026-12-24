import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { repoRoot } from "../config.mjs";
import { printLine } from "../print.mjs";
import { fetchPage, liveOptions, rawBody, writeAtomic } from "../web.mjs";
import { readJson, typed } from "./lib/jsonl.mjs";

export const PRODUCT = "wowf";
const BUILDS_URL = "https://wago.tools/api/builds";
export const foreverRoot = join(repoRoot, "data", "forever");

export function parseBuildInfo(text) {
  const [head, ...lines] = text
    .replace(/^\uFEFF/, "")
    .split(/\r?\n/)
    .filter(Boolean);
  const names = head.split("|").map((h) => h.replace(/!.*$/, ""));
  return lines.map((line) => Object.fromEntries(line.split("|").map((v, i) => [names[i], v])));
}

export function localBuild({ wowRoot, product = PRODUCT }) {
  const path = join(wowRoot, "..", ".build.info");
  if (!existsSync(path)) throw typed("BUILD_INFO_MISSING", `no .build.info at ${path}`);
  const rows = parseBuildInfo(readFileSync(path, "utf8")).filter((r) => r.Product === product);
  const row = rows.find((r) => r.Active === "1") ?? rows[0];
  if (!row) throw typed("BUILD_INFO_PRODUCT", `${path} has no row for product ${product}`);
  return { product, version: row.Version, buildKey: row["Build Key"] };
}

export function interfaceOf(version) {
  const [major, minor, patch] = version.split(".").map(Number);
  return major * 10000 + minor * 100 + patch;
}

export async function currentBuild({
  wowRoot,
  product = PRODUCT,
  web,
  maxAgeDays = 1,
  force = false,
}) {
  const local = localBuild({ wowRoot, product });
  const page = await fetchPage(BUILDS_URL, {
    ...web,
    raw: true,
    plainOnly: true,
    maxAgeDays: force ? undefined : maxAgeDays,
    force,
  });
  const list = JSON.parse(rawBody(page.text))[product] ?? [];
  const at = list.findIndex((b) => b.build_config === local.buildKey);
  const hit = list[at];
  const wago = hit
    ? {
        version: hit.version,
        buildConfig: hit.build_config,
        createdAt: hit.created_at,
        latest: at === 0,
      }
    : null;
  return { ...local, wago, via: page.via };
}

export async function clientBuild({
  config,
  web,
  product = config?.foreverProduct ?? PRODUCT,
  log = () => {},
}) {
  if (!config?.wowRoot) return null;
  try {
    const b = await currentBuild({ wowRoot: config.wowRoot, product, web });
    return `${b.version}:${b.buildKey}`;
  } catch (error) {
    try {
      const b = localBuild({ wowRoot: config.wowRoot, product });
      log(`build check reason="${error.message}"; using .build.info alone`);
      return `${b.version}:${b.buildKey}`;
    } catch {
      log(`build unknown reason="${error.message}"`);
      return null;
    }
  }
}

export const buildChanged = (current, saved) =>
  !saved ||
  saved.product !== current.product ||
  saved.version !== current.version ||
  saved.buildKey !== current.buildKey;

export const writeJsonAtomic = (path, value) =>
  writeAtomic(path, `${JSON.stringify(value, null, 2)}\n`);

export async function buildStatus({
  statePath = join(foreverRoot, "state", "build.json"),
  ...opts
}) {
  const current = await currentBuild(opts);
  const previous = readJson(statePath, null);
  const changed = buildChanged(current, previous);
  writeJsonAtomic(statePath, {
    product: current.product,
    version: current.version,
    buildKey: current.buildKey,
    wago: current.wago,
    seenAt: opts.web.now().toISOString(),
  });
  return { current, previous, changed };
}

export function readConfig(argv) {
  const i = argv.indexOf("--config");
  const path = i >= 0 ? argv[i + 1] : join(repoRoot, "tauracle.config.json");
  if (!existsSync(path))
    throw typed(
      "CONFIG_MISSING",
      `missing ${path}: copy tauracle.config.example.json and set wowRoot`,
    );
  return JSON.parse(readFileSync(path, "utf8"));
}

if (import.meta.main) {
  const argv = process.argv.slice(2);
  try {
    const config = readConfig(argv);
    const p = argv.indexOf("--product");
    const product = p >= 0 ? argv[p + 1] : (config.foreverProduct ?? PRODUCT);
    const { current, previous, changed } = await buildStatus({
      wowRoot: config.wowRoot,
      product,
      web: liveOptions(config),
    });
    const wago = current.wago ? (current.wago.latest ? "latest" : "older") : "missing";
    printLine(
      `build product=${current.product} version=${current.version} key=${current.buildKey} wago=${wago} changed=${changed} previous=${previous?.version ?? "none"}`,
    );
  } catch (error) {
    console.error(`build failed code=${error.code ?? "UNKNOWN"} reason="${error.message}"`);
    process.exitCode = 1;
  }
}
