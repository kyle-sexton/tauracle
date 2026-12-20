import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../config.mjs';

export const AUTHORITY_PATH = join(repoRoot, 'data', 'authority.json');
export const RULE_KEYS = Object.freeze([
  'order',
  'agreement',
  'uncounted',
  'unlisted',
  'tiebreak',
  'baseline',
  'fillPoints',
]);
const TIEBREAK_KEYS = Object.freeze(['kind', 'witness', 'flag', 'prefer', 'over', 'label']);

export class AuthorityError extends Error {
  constructor(message) {
    super(message);
    this.code = 'BAD_AUTHORITY';
  }
}

const isObject = (v) => v && typeof v === 'object' && !Array.isArray(v);
const isName = (v) => typeof v === 'string' && v.length > 0;

function checkRule(rule, at, fail) {
  if (!isObject(rule)) fail(at, 'must be an object');
  for (const k of Object.keys(rule))
    if (!RULE_KEYS.includes(k))
      fail(`${at}.${k}`, `unknown key (allowed: ${RULE_KEYS.join(', ')})`);
  if (!Array.isArray(rule.order) || !rule.order.length)
    fail(`${at}.order`, 'must be a non-empty array of tiers');
  const tiers = rule.order.map((tier, i) => {
    const names = Array.isArray(tier) ? tier : [tier];
    if (!names.length || !names.every(isName))
      fail(`${at}.order[${i}]`, 'must be a source name or a non-empty array of source names');
    return names;
  });
  const seen = new Set();
  for (const name of tiers.flat()) {
    if (seen.has(name)) fail(`${at}.order`, `source "${name}" is listed twice`);
    seen.add(name);
  }
  if (rule.agreement !== undefined && typeof rule.agreement !== 'boolean')
    fail(`${at}.agreement`, 'must be true or false');
  if (
    rule.uncounted !== undefined &&
    !(Array.isArray(rule.uncounted) && rule.uncounted.every((c) => seen.has(c)))
  )
    fail(`${at}.uncounted`, 'must be an array of sources in the order');
  if (rule.unlisted !== undefined && !['last', 'ignore'].includes(rule.unlisted))
    fail(`${at}.unlisted`, 'must be "last" or "ignore"');
  if (rule.fillPoints !== undefined && typeof rule.fillPoints !== 'boolean')
    fail(`${at}.fillPoints`, 'must be true or false');
  if (rule.baseline !== undefined && !seen.has(rule.baseline))
    fail(`${at}.baseline`, `"${rule.baseline}" is not in the order`);
  if (rule.tiebreak !== undefined && !Array.isArray(rule.tiebreak))
    fail(`${at}.tiebreak`, 'must be an array');
  (rule.tiebreak ?? []).forEach((t, i) => {
    const tat = `${at}.tiebreak[${i}]`;
    if (!isObject(t)) fail(tat, 'must be an object');
    for (const k of Object.keys(t))
      if (!TIEBREAK_KEYS.includes(k))
        fail(`${tat}.${k}`, `unknown key (allowed: ${TIEBREAK_KEYS.join(', ')})`);
    if (t.kind !== 'witness') fail(`${tat}.kind`, 'must be "witness"');
    for (const k of ['witness', 'prefer', 'over'])
      if (!seen.has(t[k])) fail(`${tat}.${k}`, `${JSON.stringify(t[k])} is not in the order`);
    if (!isName(t.flag)) fail(`${tat}.flag`, "must name the witness candidate's flag");
    if (new Set([t.witness, t.prefer, t.over]).size !== 3)
      fail(tat, 'witness, prefer and over must be three different sources');
  });
  return Object.freeze({
    tiers: Object.freeze(tiers.map((t) => Object.freeze([...t]))),
    agreement: rule.agreement ?? true,
    uncounted: Object.freeze([...(rule.uncounted ?? [])]),
    unlisted: rule.unlisted ?? 'last',
    tiebreak: Object.freeze(
      (rule.tiebreak ?? []).map((t) =>
        Object.freeze({ ...t, label: t.label ?? `${t.witness} ${t.flag} agrees with ${t.prefer}` }),
      ),
    ),
    baseline: rule.baseline ?? null,
    fillPoints: rule.fillPoints ?? false,
  });
}

/**
 * The checked authority table (data/authority.json) from its parsed JSON: { types: { <type>: { <field>: rule } }, source }.
 * Throws AuthorityError naming the file and the bad entry. Used by tools/forever/normalize.mjs and tools/consensus.mjs.
 *
 * Format: { version: 1, types: { <type or *>: { <field or *>: rule } } }. A field of a type takes
 * types[type][field], else types[type]['*'], else types['*']['*']; every type entry needs its own '*'. A rule:
 *   order      authority tiers, best first: each element a source name or an array of names of equal authority
 *              (listed in preference order). Required, no source twice.
 *   agreement  true: within the best tier present, the value most other sources agree with wins; a tie is unresolved.
 *              false: the tier's first source wins and any disagreement inside the tier is unresolved.
 *   uncounted  sources in the order whose agreement is not counted: their rows repeat another source's, or are measured
 *              wrong in a pattern.
 *   unlisted   "last" (default): a source the order lacks ranks after every listed one, each its own tier, by name.
 *              "ignore": such a source never takes part.
 *   tiebreak   [{ kind: "witness", witness, flag, prefer, over, label }]: when `over` won, `prefer` disagrees with it,
 *              and `witness` (its candidate's `flag` exactly true) agrees with `prefer` and not with `over`, `prefer`
 *              wins. Every named source must be in the order.
 *   baseline   a source in the order whose value is the reference: the decision says whether the winner changes it.
 *   fillPoints true: an entity-reference winner (quest start or end) also takes the spots of losing sources naming the
 *              same entity that lie beyond the field's radius of its own; default false (the winner's spots only).
 * A disagreement is settled when the winner's tier outranks the dissenter, agreement picked it, or a tie-break fired;
 * any other disagreement is unresolved: the winner is still the first in preference, and the caller reports it.
 */
export function validateAuthority(json, file = 'data/authority.json') {
  const fail = (at, problem) => {
    throw new AuthorityError(`${file}: ${at}: ${problem}`);
  };
  if (!isObject(json)) fail('(root)', 'must be an object');
  for (const k of Object.keys(json))
    if (!['version', 'types', '$comment'].includes(k))
      fail(k, 'unknown key (allowed: version, types, $comment)');
  if (json.version !== 1) fail('version', `must be 1, got ${JSON.stringify(json.version)}`);
  if (!isObject(json.types)) fail('types', 'must be an object');
  if (!isObject(json.types['*'])) fail('types.*', 'the default type is required');
  const types = {};
  for (const [type, fields] of Object.entries(json.types)) {
    if (!isObject(fields)) fail(`types.${type}`, 'must be an object of field rules');
    if (!fields['*']) fail(`types.${type}.*`, 'every type needs a "*" default rule');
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

/** The authority table in `path` (default data/authority.json), checked. */
export function loadAuthority(path = AUTHORITY_PATH) {
  let json;
  try {
    json = JSON.parse(readFileSync(path, 'utf8'));
  } catch (error) {
    throw new AuthorityError(
      `${path}: ${error.code === 'ENOENT' ? 'not found' : `not JSON (${error.message})`}`,
    );
  }
  return validateAuthority(json, path);
}

/** The rule for one field of one type. */
export function ruleFor(authority, type, field) {
  const row = authority.types[type];
  return row?.[field] ?? row?.['*'] ?? authority.types['*']['*'];
}

/** Every source a rule lists, best first. */
export const orderOf = (rule) => rule.tiers.flat();

/** [tier index, place in tier] of a source under a rule; null when the rule ignores it. */
function placeOf(rule, source) {
  for (let t = 0; t < rule.tiers.length; t += 1) {
    const i = rule.tiers[t].indexOf(source);
    if (i >= 0) return [t, i];
  }
  return rule.unlisted === 'ignore' ? null : [rule.tiers.length, 0];
}

/** A comparator of source names: listed best first, then unlisted by name. */
export function bySourceRank(rule) {
  return (a, b) => {
    const pa = placeOf(rule, a) ?? [Infinity, 0];
    const pb = placeOf(rule, b) ?? [Infinity, 0];
    return pa[0] - pb[0] || pa[1] - pb[1] || (a < b ? -1 : a > b ? 1 : 0);
  };
}

/**
 * Decides one field. `candidates`: { <source>: candidate } holding only sources that have a value (a witness rule
 * reads candidate[flag]). `compare(a, b)` of two source names: true when their values disagree, false when they agree,
 * undefined when they cannot be compared. Returns null when no source the rule admits has a value, else { winner,
 * ranked, disagree, tieBreak, basis, unresolved, changesBaseline }: basis is single, unanimous, authority, agreement,
 * tiebreak or preference (the only one that is unresolved).
 */
export function decide(rule, candidates, compare) {
  const ranked = Object.keys(candidates)
    .filter((s) => placeOf(rule, s))
    .sort(bySourceRank(rule));
  if (!ranked.length) return null;
  const tierOf = (s) => {
    const [t] = placeOf(rule, s);
    return t < rule.tiers.length ? t : `unlisted:${s}`;
  };
  let winner = ranked[0];
  let basis = null;
  let unresolved = false;
  const topTier = ranked.filter((s) => tierOf(s) === tierOf(winner));
  if (topTier.some((s) => s !== winner && compare(winner, s) === true)) {
    if (rule.agreement) {
      const support = (s) =>
        ranked.filter((o) => o !== s && !rule.uncounted.includes(o) && compare(s, o) === false)
          .length;
      const scored = topTier.map((s) => [s, support(s)]);
      const best = Math.max(...scored.map(([, n]) => n));
      const leaders = scored.filter(([, n]) => n === best).map(([s]) => s);
      winner = leaders[0];
      if (leaders.length === 1) basis = 'agreement';
      else if (leaders.some((s) => compare(leaders[0], s) === true)) unresolved = true;
      else basis = 'agreement';
    } else unresolved = true;
  }
  let tieBreak = null;
  for (const t of rule.tiebreak) {
    if (winner !== t.over || !(t.prefer in candidates) || candidates[t.witness]?.[t.flag] !== true)
      continue;
    if (
      compare(t.over, t.prefer) === true &&
      compare(t.witness, t.prefer) === false &&
      compare(t.witness, t.over) === true
    ) {
      winner = t.prefer;
      tieBreak = t.label;
      basis = 'tiebreak';
      unresolved = false;
      break;
    }
  }
  const disagree = ranked.filter((s) => s !== winner && compare(winner, s) === true);
  if (unresolved) basis = 'preference';
  else if (!basis)
    basis = ranked.length === 1 ? 'single' : disagree.length ? 'authority' : 'unanimous';
  const base = rule.baseline;
  const changesBaseline =
    base !== null && winner !== base && (!(base in candidates) || compare(winner, base) === true);
  return { winner, ranked, disagree, tieBreak, basis, unresolved, changesBaseline };
}
