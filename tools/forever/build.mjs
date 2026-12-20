// The installed WoW Forever build: the launcher's `.build.info` (in the folder above wowRoot) gives the version and
// Build Key of product `wowf`; wago.tools `/api/builds` confirms wago serves DB2 tables for that build (its
// build_config equals the Build Key). Collectors compare it with what they last ran on and skip an unchanged build.
//   node tools/forever/build.mjs [--config <path>] [--product <name>]
// prints `build product=.. version=.. key=.. wago=latest|older|missing changed=true|false previous=..` and saves the
// build to data/forever/state/build.json.
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { repoRoot } from '../config.mjs';
import { fetchPage, liveOptions, rawBody } from '../web.mjs';

export const PRODUCT = 'wowf';
export const BUILDS_URL = 'https://wago.tools/api/builds';
export const foreverRoot = join(repoRoot, 'data', 'forever');

const typed = (code, message) => Object.assign(new Error(message), { code });

/** The rows of a `.build.info` file, each keyed by column name with the `!TYPE:size` suffix removed. */
export function parseBuildInfo(text) {
  const [head, ...lines] = text
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .filter(Boolean);
  const names = head.split('|').map((h) => h.replace(/!.*$/, ''));
  return lines.map((line) => Object.fromEntries(line.split('|').map((v, i) => [names[i], v])));
}

/** { product, version, buildKey } of the product's row (the active one first) in the `.build.info` above wowRoot. */
export function localBuild({ wowRoot, product = PRODUCT }) {
  const path = join(wowRoot, '..', '.build.info');
  if (!existsSync(path)) throw typed('BUILD_INFO_MISSING', `no .build.info at ${path}`);
  const rows = parseBuildInfo(readFileSync(path, 'utf8')).filter((r) => r.Product === product);
  const row = rows.find((r) => r.Active === '1') ?? rows[0];
  if (!row) throw typed('BUILD_INFO_PRODUCT', `${path} has no row for product ${product}`);
  return { product, version: row.Version, buildKey: row['Build Key'] };
}

/** The TOC interface number of a client version. */
export function interfaceOf(version) {
  const [major, minor, patch] = version.split('.').map(Number);
  return major * 10000 + minor * 100 + patch;
}

/**
 * The local build plus `wago`: { version, buildConfig, createdAt, latest } for wago's entry with the same build key,
 * or null when wago does not list it. `web` is tools/web.mjs fetchPage options; the build list is cached for
 * maxAgeDays (default 1), so a same-day call makes no request.
 */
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

/**
 * The client build as one string (`<version>:<buildKey>`) for build gates: currentBuild's local build (the wago
 * check is cached a day), else .build.info alone when wago cannot be read; null without a readable install.
 */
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

/** True unless saved names the same product, version and build key. */
export const buildChanged = (current, saved) =>
  !saved ||
  saved.product !== current.product ||
  saved.version !== current.version ||
  saved.buildKey !== current.buildKey;

const readJson = (path) => (existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : null);

export function writeJsonAtomic(path, value) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.tmp`;
  writeFileSync(tmp, `${JSON.stringify(value, null, 2)}\n`);
  renameSync(tmp, path);
}

/** { current, previous, changed } against statePath, then saves current there. */
export async function buildStatus({
  statePath = join(foreverRoot, 'state', 'build.json'),
  ...opts
}) {
  const current = await currentBuild(opts);
  const previous = readJson(statePath);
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

/** Reads --config <path> (default tauracle.config.json) and returns its contents. */
export function readConfig(argv) {
  const i = argv.indexOf('--config');
  const path = i >= 0 ? argv[i + 1] : join(repoRoot, 'tauracle.config.json');
  if (!existsSync(path))
    throw typed(
      'CONFIG_MISSING',
      `missing ${path}: copy tauracle.config.example.json and set wowRoot`,
    );
  return JSON.parse(readFileSync(path, 'utf8'));
}

if (import.meta.main) {
  const argv = process.argv.slice(2);
  try {
    const config = readConfig(argv);
    const p = argv.indexOf('--product');
    const product = p >= 0 ? argv[p + 1] : (config.foreverProduct ?? PRODUCT);
    const { current, previous, changed } = await buildStatus({
      wowRoot: config.wowRoot,
      product,
      web: liveOptions(config),
    });
    const wago = current.wago ? (current.wago.latest ? 'latest' : 'older') : 'missing';
    console.log(
      `build product=${current.product} version=${current.version} key=${current.buildKey} wago=${wago} changed=${changed} previous=${previous?.version ?? 'none'}`,
    );
  } catch (error) {
    console.error(`build failed code=${error.code ?? 'UNKNOWN'} reason="${error.message}"`);
    process.exitCode = 1;
  }
}
