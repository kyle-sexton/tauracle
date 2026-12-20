import { existsSync, readdirSync, writeFileSync, mkdirSync, renameSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { repoRoot } from '../config.mjs';
import { badLines, readJsonl } from './lib/jsonl.mjs';
import { loadAuthority, orderOf, ruleFor } from './vet.mjs';
import { textKey } from './values.mjs';

export const RADIUS = 3;
/**
 * What judges a fact, best first: what the server told this client and the client's tables, then what players' clients
 * recorded. Without either, the value two other GROUPS agree on. No source is judged by its own group.
 */
export const EVIDENCE = Object.freeze({
  client: ['client-cache', 'db2'],
  game: ['saves', 'eglink'],
});
/** Sources that copy one another or a common origin, by origin; a source not named is its own group. */
export const GROUPS = Object.freeze({
  'wowhead-list': 'wowhead',
  'wowhead-tooltip': 'wowhead',
  'wowhead-page': 'wowhead',
  spoken: 'eglink',
  'dungeon-journal': 'wowhead',
  saves: 'game',
  'client-cache': 'client',
  db2: 'client',
});
/** ForeverDB's places are the quest database's: where that one and a page differ, it repeats the first. */
const PLACE_GROUPS = Object.freeze({ foreverdb: 'questie' });
const groupOf = (source, field) =>
  (field.endsWith('.place') && PLACE_GROUPS[source]) || GROUPS[source] || source;
const EXAMPLES = 5;

const key = (e) => `${e.kind}:${e.id}`;
const people = (list) => {
  const found = (list ?? [])
    .filter((e) => (e.kind === 'npc' || e.kind === 'object') && e.id > 0)
    .map(key);
  return found.length ? found : undefined;
};
const near = (a, b) => a.uiMapId === b.uiMapId && Math.hypot(a.x - b.x, a.y - b.y) <= RADIUS;
const anyOf = (a, b) => a.some((x) => b.includes(x));
const anyNear = (a, b) => a.some((p) => b.some((q) => near(p, q)));
const span = (f) => {
  const seen = f.extra?.seen?.levels ?? f.extra?.levels;
  if (seen?.length) return [Math.min(...seen), Math.max(...seen)];
  return f.level > 0 ? [f.minLevel > 0 ? f.minLevel : f.level, f.level] : undefined;
};

/** field -> { of(fields): a source's claim or undefined, same(claim, truth), pattern(claim, truth) names how a wrong claim is wrong }. */
export const FIELDS = Object.freeze({
  'quest.name': {
    of: (f) => f.name || undefined,
    same: (a, b) => textKey(a) === textKey(b),
    pattern: () => 'another name',
  },
  'quest.level': {
    of: (f) => (f.level > 0 ? f.level : undefined),
    same: (a, b) => a === b,
    pattern: (a, b) => (a > b ? 'too high' : 'too low'),
  },
  'quest.minLevel': {
    of: (f) => (f.minLevel > 0 ? f.minLevel : undefined),
    same: (a, b) => a === b,
    pattern: (a, b) => (a > b ? 'too high' : 'too low'),
  },
  'quest.side': {
    of: (f) => f.faction,
    same: (a, b) => a === b,
    pattern: (a, b) => `${a} for ${b}`,
  },
  'quest.giver': {
    of: (f) => people(f.starts ?? f.extra?.seen?.starts),
    same: anyOf,
    pattern: (a, b) => `${a[0].split(':')[0]} for ${b[0].split(':')[0]}`,
  },
  'quest.ender': {
    of: (f) => people(f.ends ?? f.extra?.seen?.ends),
    same: anyOf,
    pattern: (a, b) => `${a[0].split(':')[0]} for ${b[0].split(':')[0]}`,
  },
  'npc.name': {
    of: (f) => f.name || undefined,
    same: (a, b) => textKey(a) === textKey(b),
    pattern: () => 'another name',
  },
  'npc.level': {
    of: span,
    same: (a, b) => a[0] <= b[0] && a[1] >= b[1],
    pattern: (a, b) => (a[1] < b[1] ? 'too low' : 'too high'),
  },
  'npc.place': {
    of: (f) => (f.spawns?.length ? f.spawns : f.extra?.seen?.at),
    same: anyNear,
    pattern: (a, b) =>
      a.some((p) => b.some((q) => q.uiMapId === p.uiMapId))
        ? 'elsewhere on the map'
        : 'on another map',
  },
  'object.name': {
    of: (f) => f.name || undefined,
    same: (a, b) => textKey(a) === textKey(b),
    pattern: () => 'another name',
  },
  'object.place': {
    of: (f) => (f.spawns?.length ? f.spawns : f.extra?.seen?.at),
    same: anyNear,
    pattern: (a, b) =>
      a.some((p) => b.some((q) => q.uiMapId === p.uiMapId))
        ? 'elsewhere on the map'
        : 'on another map',
  },
});

/** Claims: { <field>: Map id -> { <source>: claim } }. `records`: async iterables of { source, type, id, fields }. */
export async function claimsOf(records) {
  const claims = Object.fromEntries(Object.keys(FIELDS).map((f) => [f, new Map()]));
  const put = (field, id, source, claim) => {
    if (claim === undefined || claim === null) return;
    const at = claims[field].get(id) ?? claims[field].set(id, {}).get(id);
    at[source] =
      Array.isArray(at[source]) && field.startsWith('quest.')
        ? [...new Set([...at[source], ...claim])]
        : claim;
  };
  for await (const { source, type, id, fields } of records) {
    for (const [field, spec] of Object.entries(FIELDS))
      if (field.startsWith(`${type}.`)) put(field, id, source, spec.of(fields));
    for (const quest of fields.extra?.questStarts ?? [])
      put('quest.giver', quest, source, [`${type}:${id}`]);
    for (const quest of fields.extra?.questEnds ?? [])
      put('quest.ender', quest, source, [`${type}:${id}`]);
  }
  return claims;
}

const PEOPLE = new Set(['quest.giver', 'quest.ender']);
/** Whether a source of another group lists the claimed giver beside the seen one: players saw one of several. */
const bothListed = (field, source, given, claim, seen) =>
  Object.entries(given).some(
    ([s, list]) =>
      groupOf(s, field) !== groupOf(source, field) && anyOf(list, claim) && anyOf(list, seen),
  );

/** { tier, value } the sources other than `source`'s group give for one fact, or null when nothing settles it. */
function truthFor(field, source, given, same) {
  const others = Object.keys(given).filter((s) => groupOf(s, field) !== groupOf(source, field));
  for (const [tier, names] of Object.entries(EVIDENCE)) {
    const best = names.find((s) => others.includes(s));
    if (best) return { tier, value: given[best] };
  }
  for (const a of others) {
    if (
      others.some(
        (b) =>
          groupOf(b, field) !== groupOf(a, field) &&
          same(given[a], given[b]) &&
          same(given[b], given[a]),
      )
    )
      return { tier: 'agreement', value: given[a] };
  }
  return null;
}

/**
 * { <source>: { facts, fields: { <field>: { claims, client|game|agreement: [right, judged], wrong: { <pattern>: { count, ids } } } } } }
 * and duels [{ field, a, b, aRight, bRight }]: facts both sources give, evidence settles and exactly one has right.
 */
export function measure(claims) {
  const sources = {};
  const duels = new Map();
  for (const [field, byId] of Object.entries(claims)) {
    const { same, pattern } = FIELDS[field];
    for (const [id, given] of byId) {
      const verdicts = {};
      for (const [source, claim] of Object.entries(given)) {
        sources[source] ??= { facts: 0, fields: {} };
        const s = sources[source];
        s.fields[field] ??= { claims: 0, wrong: {} };
        const row = s.fields[field];
        s.facts += 1;
        row.claims += 1;
        const truth = truthFor(field, source, given, same);
        const sawOnlyPart = EVIDENCE.game.includes(source);
        const bothPartial = sawOnlyPart && field === 'npc.level' && truth?.tier === 'game';
        if (!truth || bothPartial) continue;
        const right = sawOnlyPart ? same(truth.value, claim) : same(claim, truth.value);
        if (!right && PEOPLE.has(field) && bothListed(field, source, given, claim, truth.value))
          continue;
        row[truth.tier] ??= [0, 0];
        const score = row[truth.tier];
        score[0] += right ? 1 : 0;
        score[1] += 1;
        if (truth.tier !== 'agreement') verdicts[source] = right;
        if (!right) {
          const wrongKey = pattern(claim, truth.value);
          row.wrong[wrongKey] ??= { count: 0, ids: [] };
          const w = row.wrong[wrongKey];
          w.count += 1;
          if (w.ids.length < EXAMPLES) w.ids.push(id);
        }
      }
      const judged = Object.keys(verdicts).sort();
      for (const a of judged) {
        for (const b of judged) {
          if (a >= b || verdicts[a] === verdicts[b]) continue;
          const at = `${field}|${a}|${b}`;
          const d = duels.get(at) ?? duels.set(at, { field, a, b, aRight: 0, bRight: 0 }).get(at);
          d[verdicts[a] ? 'aRight' : 'bRight'] += 1;
        }
      }
    }
  }
  return {
    sources,
    duels: [...duels.values()].sort((x, y) => y.aRight + y.bRight - x.aRight - x.bRight),
  };
}

/** [right, judged] of one source over its fields and tiers; `direct` leaves agreement out. */
export function totals(entry, { direct = false } = {}) {
  const tiers = direct ? ['client', 'game'] : ['client', 'game', 'agreement'];
  return Object.values(entry?.fields ?? {})
    .flatMap((f) => tiers.map((t) => f[t]).filter(Boolean))
    .reduce(([r, n], [a, b]) => [r + a, n + b], [0, 0]);
}

const RANK_FIELD = {
  'quest.side': ['quest', 'faction'],
  'quest.giver': ['quest', 'starts'],
  'quest.ender': ['quest', 'ends'],
  'npc.place': ['npc', 'spawns'],
  'object.place': ['object', 'spawns'],
};
/** A duel speaks against the ranking once the lower source won this many and this share of them. */
export const CLEAR = Object.freeze({ wins: 20, share: 0.67 });

/** The duels a lower ranked source clearly wins under the authority table. */
export function againstRanking(duels, authority = loadAuthority()) {
  return duels.flatMap((d) => {
    const [type, field] = RANK_FIELD[d.field] ?? d.field.split('.');
    const rule = ruleFor(authority, type, field);
    const listed = orderOf(rule);
    const tier = (s) => rule.tiers.findIndex((t) => t.includes(s));
    if (!listed.includes(d.a) || !listed.includes(d.b) || tier(d.a) === tier(d.b)) return [];
    const [upper, lower, wins] =
      tier(d.a) < tier(d.b) ? [d.a, d.b, d.bRight] : [d.b, d.a, d.aRight];
    return wins >= CLEAR.wins && wins / (d.aRight + d.bRight) >= CLEAR.share
      ? [{ field: d.field, upper, lower, wins, of: d.aRight + d.bRight }]
      : [];
  });
}

/** Every source's records; `unread` ({ <source>: [text] }) gets what of a source could not be read. */
async function* recordsUnder(outDir, unread) {
  for (const source of existsSync(outDir) ? readdirSync(outDir).sort() : []) {
    for (const type of ['quest', 'npc', 'object']) {
      const path = join(outDir, source, `${type}.jsonl`);
      if (!existsSync(path)) continue;
      const bad = [];
      try {
        for await (const r of readJsonl(path, { onBad: (line) => bad.push(line) })) {
          if (r?.fields) yield { source, type, id: r.id, fields: r.fields };
        }
      } catch (error) {
        unread[source] ??= [];
        unread[source].push(`${type}: ${error.code ?? error.message}`);
      }
      if (bad.length) {
        unread[source] ??= [];
        unread[source].push(badLines(`${type}.jsonl`, bad));
      }
    }
  }
}

/** Measures the sources under `root` and writes <root>/state/accuracy.json; `unread` names what of a source was left out. */
export async function runAccuracy({
  root = join(repoRoot, 'data', 'forever'),
  now = () => new Date(),
} = {}) {
  const unread = {};
  const measured = measure(await claimsOf(recordsUnder(join(root, 'out'), unread)));
  const result = { measuredAt: now().toISOString(), ...measured, unread };
  const path = join(root, 'state', 'accuracy.json');
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(`${path}.tmp`, `${JSON.stringify(result, null, 1)}\n`);
  renameSync(`${path}.tmp`, path);
  return result;
}

const rate = ([right, n]) => `${right}/${n} ${((100 * right) / n).toFixed(1)}%`;

/** The fields whose ranking the evidence contradicts, as text lines. */
export function formatAgainst(duels, authority) {
  const against = againstRanking(duels, authority);
  return [
    'against the ranking (data/authority.json):',
    ...(against.length
      ? against.map(
          (d) =>
            `  ${d.field}: ${d.lower} is right in ${d.wins} of ${d.of} disagreements with ${d.upper}, which ranks above it`,
        )
      : ['  nothing']),
  ];
}

/** The measurement as text lines. */
export function formatAccuracy({ sources, duels, unread = {} }, authority) {
  const lines = Object.entries(unread).map(
    ([source, what]) => `${source} could not be read in full: ${what.join('; ')}`,
  );
  for (const [source, s] of Object.entries(sources).sort(([a], [b]) => (a < b ? -1 : 1))) {
    lines.push(`${source} facts=${s.facts}`);
    for (const [field, f] of Object.entries(s.fields)) {
      const tiers =
        ['client', 'game', 'agreement']
          .filter((t) => f[t])
          .map((t) => `${t} ${rate(f[t])}`)
          .join(', ') || 'nothing to judge it by';
      const wrong = Object.entries(f.wrong)
        .sort(([, a], [, b]) => b.count - a.count)
        .slice(0, 3)
        .map(([p, w]) => `${p} x${w.count} (${w.ids.join(',')})`)
        .join('; ');
      lines.push(`  ${field} claims=${f.claims}: ${tiers}${wrong ? ` | wrong: ${wrong}` : ''}`);
    }
  }
  return [...lines, ...formatAgainst(duels, authority)];
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { out: { type: 'string' }, json: { type: 'boolean' } } });
  const result = await runAccuracy({ root: values.out });
  console.log(values.json ? JSON.stringify(result, null, 1) : formatAccuracy(result).join('\n'));
}
