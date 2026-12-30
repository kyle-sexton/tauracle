import { readFileSync } from "node:fs";
import { join } from "node:path";

import { repoRoot } from "../config.mjs";

const AUTHORITY_PATH = join(repoRoot, "data", "authority.json");
const RULE_KEYS = Object.freeze([
  "order",
  "agreement",
  "uncounted",
  "unlisted",
  "tiebreak",
  "baseline",
  "fillPoints",
]);
const TIEBREAK_KEYS = Object.freeze(["kind", "witness", "flag", "prefer", "over", "label"]);

export class AuthorityError extends Error {
  constructor(message) {
    super(message);
    this.code = "BAD_AUTHORITY";
  }
}

const isObject = (v) => v && typeof v === "object" && !Array.isArray(v);
const isName = (v) => typeof v === "string" && v.length > 0;

function checkTiers(rule, at, fail) {
  if (!Array.isArray(rule.order) || !rule.order.length)
    fail(`${at}.order`, "must be a non-empty array of tiers");
  const tiers = rule.order.map((tier, i) => {
    const names = Array.isArray(tier) ? tier : [tier];
    if (!names.length || !names.every(isName))
      fail(`${at}.order[${i}]`, "must be a source name or a non-empty array of source names");
    return names;
  });
  const seen = new Set();
  for (const name of tiers.flat()) {
    if (seen.has(name)) fail(`${at}.order`, `source "${name}" is listed twice`);
    seen.add(name);
  }
  return { tiers, seen };
}

function checkTiebreak(t, tat, seen, fail) {
  if (!isObject(t)) fail(tat, "must be an object");
  for (const k of Object.keys(t))
    if (!TIEBREAK_KEYS.includes(k))
      fail(`${tat}.${k}`, `unknown key (allowed: ${TIEBREAK_KEYS.join(", ")})`);
  if (t.kind !== "witness") fail(`${tat}.kind`, 'must be "witness"');
  for (const k of ["witness", "prefer", "over"])
    if (!seen.has(t[k])) fail(`${tat}.${k}`, `${JSON.stringify(t[k])} is not in the order`);
  if (!isName(t.flag)) fail(`${tat}.flag`, "must name the witness candidate's flag");
  if (new Set([t.witness, t.prefer, t.over]).size !== 3)
    fail(tat, "witness, prefer and over must be three different sources");
}

function checkRuleOptions(rule, at, seen, fail) {
  if (rule.agreement !== undefined && typeof rule.agreement !== "boolean")
    fail(`${at}.agreement`, "must be true or false");
  if (
    rule.uncounted !== undefined &&
    !(Array.isArray(rule.uncounted) && rule.uncounted.every((c) => seen.has(c)))
  )
    fail(`${at}.uncounted`, "must be an array of sources in the order");
  if (rule.unlisted !== undefined && !["last", "ignore"].includes(rule.unlisted))
    fail(`${at}.unlisted`, 'must be "last" or "ignore"');
  if (rule.fillPoints !== undefined && typeof rule.fillPoints !== "boolean")
    fail(`${at}.fillPoints`, "must be true or false");
  if (rule.baseline !== undefined && !seen.has(rule.baseline))
    fail(`${at}.baseline`, `"${rule.baseline}" is not in the order`);
  if (rule.tiebreak !== undefined && !Array.isArray(rule.tiebreak))
    fail(`${at}.tiebreak`, "must be an array");
}

function checkRule(rule, at, fail) {
  if (!isObject(rule)) fail(at, "must be an object");
  for (const k of Object.keys(rule))
    if (!RULE_KEYS.includes(k))
      fail(`${at}.${k}`, `unknown key (allowed: ${RULE_KEYS.join(", ")})`);
  const { tiers, seen } = checkTiers(rule, at, fail);
  checkRuleOptions(rule, at, seen, fail);
  for (const [i, t] of (rule.tiebreak ?? []).entries())
    checkTiebreak(t, `${at}.tiebreak[${i}]`, seen, fail);
  return Object.freeze({
    tiers: Object.freeze(tiers.map((t) => Object.freeze([...t]))),
    agreement: rule.agreement ?? true,
    uncounted: Object.freeze([...(rule.uncounted ?? [])]),
    unlisted: rule.unlisted ?? "last",
    tiebreak: Object.freeze(
      (rule.tiebreak ?? []).map((t) =>
        Object.freeze({ ...t, label: t.label ?? `${t.witness} ${t.flag} agrees with ${t.prefer}` }),
      ),
    ),
    baseline: rule.baseline ?? null,
    fillPoints: rule.fillPoints ?? false,
  });
}

export function validateAuthority(json, file = "data/authority.json") {
  const fail = (at, problem) => {
    throw new AuthorityError(`${file}: ${at}: ${problem}`);
  };
  if (!isObject(json)) fail("(root)", "must be an object");
  for (const k of Object.keys(json))
    if (!["version", "types", "$comment"].includes(k))
      fail(k, "unknown key (allowed: version, types, $comment)");
  if (json.version !== 1) fail("version", `must be 1, got ${JSON.stringify(json.version)}`);
  if (!isObject(json.types)) fail("types", "must be an object");
  if (!isObject(json.types["*"])) fail("types.*", "the default type is required");
  const types = {};
  for (const [type, fields] of Object.entries(json.types)) {
    if (!isObject(fields)) fail(`types.${type}`, "must be an object of field rules");
    if (!fields["*"]) fail(`types.${type}.*`, 'every type needs a "*" default rule');
    types[type] = Object.freeze(
      Object.fromEntries(
        Object.entries(fields).map(([field, rule]) => [
          field,
          checkRule(rule, `types.${type}.${field}`, fail),
        ]),
      ),
    );
  }
  return Object.freeze({ types: Object.freeze(types), source: json });
}

export function loadAuthority(path = AUTHORITY_PATH) {
  let json;
  try {
    json = JSON.parse(readFileSync(path, "utf8"));
  } catch (error) {
    throw new AuthorityError(
      `${path}: ${error.code === "ENOENT" ? "not found" : `not JSON (${error.message})`}`,
    );
  }
  return validateAuthority(json, path);
}

export function ruleFor(authority, type, field) {
  const row = authority.types[type];
  return row?.[field] ?? row?.["*"] ?? authority.types["*"]["*"];
}

export const orderOf = (rule) => rule.tiers.flat();

function placeOf(rule, source) {
  for (let t = 0; t < rule.tiers.length; t += 1) {
    const i = rule.tiers[t].indexOf(source);
    if (i >= 0) return [t, i];
  }
  return rule.unlisted === "ignore" ? null : [rule.tiers.length, 0];
}

export function bySourceRank(rule) {
  return (a, b) => {
    const pa = placeOf(rule, a) ?? [Number.POSITIVE_INFINITY, 0];
    const pb = placeOf(rule, b) ?? [Number.POSITIVE_INFINITY, 0];
    return pa[0] - pb[0] || pa[1] - pb[1] || (a < b ? -1 : a > b ? 1 : 0);
  };
}

function resolveTopTier({ rule, ranked, topTier, winner, agree, differ }) {
  if (!topTier.some((s) => s !== winner && differ(winner, s))) return { winner, basis: null };
  if (!rule.agreement) return { winner, basis: "preference" };
  const support = (s) =>
    ranked.filter((o) => o !== s && !rule.uncounted.includes(o) && agree(s, o)).length;
  const scored = topTier.map((s) => [s, support(s)]);
  const best = Math.max(...scored.map(([, n]) => n));
  const leaders = scored.filter(([, n]) => n === best).map(([s]) => s);
  const nextWinner = leaders[0];
  const tied = leaders.length > 1 && leaders.some((s) => differ(nextWinner, s));
  return { winner: nextWinner, basis: tied ? "preference" : "agreement" };
}

function applyTiebreak({ rule, candidates, winner, agree, differ }) {
  for (const t of rule.tiebreak) {
    const flag = candidates[t.witness]?.[t.flag];
    const flagged = typeof flag === "boolean" && flag;
    if (winner !== t.over || !(t.prefer in candidates) || !flagged) continue;
    if (differ(t.over, t.prefer) && agree(t.witness, t.prefer) && differ(t.witness, t.over))
      return { winner: t.prefer, tieBreak: t.label, basis: "tiebreak" };
  }
  return null;
}

export function decide(rule, candidates, compare) {
  const ranked = Object.keys(candidates)
    .filter((s) => placeOf(rule, s))
    .sort(bySourceRank(rule));
  if (!ranked.length) return null;
  const differ = (a, b) => compare(a, b) ?? false;
  const agree = (a, b) => !(compare(a, b) ?? true);
  const tierOf = (s) => {
    const [t] = placeOf(rule, s);
    return t < rule.tiers.length ? t : `unlisted:${s}`;
  };
  const topTier = ranked.filter((s) => tierOf(s) === tierOf(ranked[0]));
  let { winner, basis } = resolveTopTier({
    rule,
    ranked,
    topTier,
    winner: ranked[0],
    agree,
    differ,
  });
  let tieBreak = null;
  const broken = applyTiebreak({ rule, candidates, winner, agree, differ });
  if (broken) ({ winner, tieBreak, basis } = broken);
  const disagree = ranked.filter((s) => s !== winner && differ(winner, s));
  basis ??= ranked.length === 1 ? "single" : disagree.length ? "authority" : "unanimous";
  const base = rule.baseline;
  const changesBaseline =
    base !== null && winner !== base && (!(base in candidates) || differ(winner, base));
  return {
    winner,
    ranked,
    disagree,
    tieBreak,
    basis,
    unresolved: basis === "preference",
    changesBaseline,
  };
}
