// Client-side game data for the installed Forever build: wago.tools serves each DB2 table as CSV per build
// (https://wago.tools/db2/<Table>/csv?build=<version>, Last-Modified, 304 to If-Modified-Since). TABLE_MAP says which
// table feeds which contract type and how its columns become record fields; tables of one type join on the record id
// (`key`, default ID), on a column of the type's first table (`via`), or serve name lookups (`lookup`).
//   node tools/forever/db2.mjs [--type <t>[,<t>]] [--ids a-b] [--max <n>] [--dry-run] [--force] [--config <path>] [--out <dir>]
// Skips with no request when data/forever/out/db2/manifest.json already holds every requested type for the installed
// build; --force revalidates each CSV with a conditional request. Writes <type>.jsonl (contract records, sorted by
// id) and manifest.json: per table rows/via/hash/orphans, absent and failed tables, per type expected (ids in the
// type's identity tables), collected, missing, failed and hiddenInClient (ids without a row in the type's name table).
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fetchPage, liveOptions, rawBody } from '../web.mjs';
import {
  buildChanged,
  currentBuild,
  foreverRoot,
  localBuild,
  PRODUCT,
  readConfig,
  writeJsonAtomic,
} from './build.mjs';
import { parseCsv } from './lib/csv.mjs';

const SOURCE = 'db2';
const MISSING_CAP = 1000;
const PROGRESS_EVERY = 500;

const num = (s) => (s === undefined || s === '' ? undefined : Number(s));
/** A reference id: 0 means none. */
const ref = (s) => (num(s) ? num(s) : undefined);
const text = (s) => (s === undefined || s === '' ? undefined : s);
const nonzero = (values) => values.map(num).filter((v) => v);
const series = (row, prefix) => {
  const out = [];
  for (let i = 0; row[`${prefix}${i}`] !== undefined; i += 1) out.push(row[`${prefix}${i}`]);
  return out;
};
const listOrUndefined = (list) => (list.length ? list : undefined);
const RANK = /^Rank (\d+)$/;

/**
 * wago table -> { type, fields(row|rows, lookup) } plus how it joins: `identity` (rows are records of the type, by
 * ID), `key` (column holding the record id; `many` collects every row), `via` (column of the type's first table whose
 * value is this table's ID), `lookup` (read only through lookup(table, id)), `where` (rows to keep), `named` (the
 * table whose absence makes a record hidden in the client), `needs` (lookup tables from other types).
 */
export const TABLE_MAP = {
  Item: {
    type: 'item',
    identity: true,
    fields: (r) => ({
      class: num(r.ClassID),
      subclass: num(r.SubclassID),
      slot: num(r.InventoryType),
    }),
  },
  ItemSparse: {
    type: 'item',
    identity: true,
    named: true,
    fields: (r) => {
      const stats = series(r, 'StatModifier_bonusStat_')
        .map((stat, i) => ({ stat: num(stat), allocation: num(r[`StatPercentEditor_${i}`]) }))
        .filter((s) => s.stat !== -1);
      const skill = ref(r.RequiredSkill);
      return {
        name: text(r.Display_lang),
        quality: num(r.OverallQualityID),
        itemLevel: num(r.ItemLevel),
        minLevel: num(r.RequiredLevel),
        classes: num(r.AllowableClass),
        races: num(r.AllowableRace_0),
        extra: {
          description: text(r.Description_lang),
          statAllocations: listOrUndefined(stats),
          sellPrice: num(r.SellPrice),
          buyPrice: num(r.BuyPrice),
          bonding: num(r.Bonding),
          startQuestId: ref(r.StartQuestID),
          itemSetId: ref(r.ItemSet),
          requiredSkill: skill,
          requiredSkillRank: skill ? num(r.RequiredSkillRank) : undefined,
        },
      };
    },
  },
  SpellName: {
    type: 'spell',
    identity: true,
    named: true,
    fields: (r) => ({ name: text(r.Name_lang) }),
  },
  Spell: {
    type: 'spell',
    identity: true,
    fields: (r) => {
      const rank = RANK.exec(r.NameSubtext_lang ?? '');
      return {
        rank: rank ? Number(rank[1]) : undefined,
        extra: {
          subtext: rank ? undefined : text(r.NameSubtext_lang),
          description: text(r.Description_lang),
          auraDescription: text(r.AuraDescription_lang),
        },
      };
    },
  },
  SpellLevels: {
    type: 'spell',
    key: 'SpellID',
    where: (r) => r.DifficultyID === '0',
    fields: (r) => ({
      extra: { baseLevel: num(r.BaseLevel), maxLevel: num(r.MaxLevel) },
      level: num(r.SpellLevel),
    }),
  },
  SpellMisc: {
    type: 'spell',
    key: 'SpellID',
    where: (r) => r.DifficultyID === '0',
    fields: (r) => ({ school: num(r.SchoolMask) }),
  },
  Talent: {
    type: 'talent',
    identity: true,
    needs: ['SpellName'],
    fields: (r, lookup) => {
      const ranks = nonzero(series(r, 'SpellRank_'));
      const prereqs = series(r, 'PrereqTalent_')
        .map((id, i) => ({ talentId: num(id), rank: num(r[`PrereqRank_${i}`]) }))
        .filter((p) => p.talentId);
      return {
        name: ranks.length ? text(lookup('SpellName', ranks[0])?.Name_lang) : undefined,
        extra: {
          tabId: num(r.TabID),
          tier: num(r.TierID),
          column: num(r.ColumnIndex),
          ranks,
          prereqs: listOrUndefined(prereqs),
        },
      };
    },
  },
  TalentTab: {
    type: 'talent',
    via: 'TabID',
    fields: (r) => ({
      classes: num(r.ClassMask),
      extra: { tabName: text(r.Name_lang), tabOrder: num(r.OrderIndex) },
    }),
  },
  SkillLine: {
    type: 'skill',
    identity: true,
    fields: (r) => ({
      name: text(r.DisplayName_lang),
      extra: {
        description: text(r.Description_lang),
        categoryId: num(r.CategoryID),
        parentSkillLineId: ref(r.ParentSkillLineID),
      },
    }),
  },
  SkillLineAbility: {
    type: 'skill',
    key: 'SkillLine',
    many: true,
    fields: (rows) => ({
      extra: {
        abilities: rows
          .map((r) => ({
            id: num(r.ID),
            spellId: num(r.Spell),
            minSkillRank: num(r.MinSkillLineRank),
            classMask: num(r.ClassMask),
            acquireMethod: num(r.AcquireMethod),
            trivialHigh: num(r.TrivialSkillLineRankHigh),
            trivialLow: num(r.TrivialSkillLineRankLow),
          }))
          .sort((a, b) => a.id - b.id),
      },
    }),
  },
  AreaTable: {
    type: 'zone',
    identity: true,
    fields: (r) => ({
      name: text(r.AreaName_lang),
      extra: {
        internalName: text(r.ZoneName),
        mapId: num(r.ContinentID),
        parentAreaId: ref(r.ParentAreaID),
        explorationLevel: num(r.ExplorationLevel),
        factionGroupMask: num(r.FactionGroupMask),
      },
    }),
  },
  Map: {
    type: 'zone',
    via: 'ContinentID',
    fields: (r) => ({ extra: { mapName: text(r.MapName_lang) } }),
  },
  UiMapAssignment: {
    type: 'zone',
    key: 'AreaID',
    many: true,
    needs: ['UiMap'],
    fields: (rows, lookup) => {
      const ids = [...new Set(rows.map((r) => num(r.UiMapID)))].sort((a, b) => a - b);
      return {
        extra: {
          uiMapId: ids[0],
          uiMaps: ids.map((id) => ({ id, name: text(lookup('UiMap', id)?.Name_lang) })),
        },
      };
    },
  },
  UiMap: { type: 'zone', lookup: true },
  TaxiNodes: {
    type: 'taxi',
    identity: true,
    fields: (r) => ({
      name: text(r.Name_lang),
      extra: {
        mapId: num(r.ContinentID),
        position: { x: num(r.Pos_0), y: num(r.Pos_1), z: num(r.Pos_2) },
        flags: num(r.Flags),
        mountCreatureIds: series(r, 'MountCreatureID_').map(num),
      },
    }),
  },
  TaxiPath: {
    type: 'taxi',
    key: 'FromTaxiNode',
    many: true,
    fields: (rows) => ({
      extra: {
        paths: rows
          .map((r) => ({ id: num(r.ID), to: num(r.ToTaxiNode), cost: num(r.Cost) }))
          .sort((a, b) => a.id - b.id),
      },
    }),
  },
  Faction: {
    type: 'faction',
    identity: true,
    fields: (r) => {
      const reputation = series(r, 'ReputationBase_')
        .map((base, slot) => ({
          slot,
          raceMasks: series(r, `ReputationRaceMasks${slot}_`).map(num),
          classMask: num(r[`ReputationClassMask_${slot}`]),
          base: num(base),
          max: num(r[`ReputationMax_${slot}`]),
          flags: num(r[`ReputationFlags_${slot}`]),
        }))
        .filter((e) => e.raceMasks.some(Boolean) || e.classMask || e.base || e.max || e.flags);
      return {
        name: text(r.Name_lang),
        extra: {
          description: text(r.Description_lang),
          reputationIndex: num(r.ReputationIndex),
          parentFactionId: ref(r.ParentFactionID),
          reputation: listOrUndefined(reputation),
        },
      };
    },
  },
  ItemSet: {
    type: 'itemset',
    identity: true,
    fields: (r) => {
      const skill = ref(r.RequiredSkill);
      return {
        name: text(r.Name_lang),
        extra: {
          itemIds: nonzero(series(r, 'ItemID_')),
          requiredSkill: skill,
          requiredSkillRank: skill ? num(r.RequiredSkillRank) : undefined,
        },
      };
    },
  },
  DungeonEncounter: {
    type: 'encounter',
    identity: true,
    fields: (r) => ({
      name: text(r.Name_lang),
      extra: {
        mapId: num(r.MapID),
        difficultyId: num(r.DifficultyID),
        orderIndex: num(r.OrderIndex),
        faction: num(r.Faction),
      },
    }),
  },
  QuestV2: {
    type: 'quest',
    identity: true,
    fields: (r) => ({ extra: { uniqueBitFlag: num(r.UniqueBitFlag) } }),
  },
};

export const TYPES = [...new Set(Object.values(TABLE_MAP).map((d) => d.type))];

export const tableUrl = (table, version) => `https://wago.tools/db2/${table}/csv?build=${version}`;

const sha256 = (s) => createHash('sha256').update(s).digest('hex');

function writeTextAtomic(path, body) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.tmp`;
  writeFileSync(tmp, body);
  renameSync(tmp, path);
}

/** Removes undefined values (and an empty `extra`) so a field the source lacks is absent. */
function clean(part) {
  const out = {};
  for (const [k, v] of Object.entries(part)) {
    if (v === undefined) continue;
    if (k === 'extra') {
      const extra = clean(v);
      if (Object.keys(extra).length) out.extra = extra;
    } else if (v && typeof v === 'object' && !Array.isArray(v)) out[k] = clean(v);
    else if (Array.isArray(v)) out[k] = v.map((e) => (e && typeof e === 'object' ? clean(e) : e));
    else out[k] = v;
  }
  return out;
}

function merge(fields, part) {
  for (const [k, v] of Object.entries(clean(part))) {
    if (k === 'extra') fields.extra = { ...fields.extra, ...v };
    else fields[k] = v;
  }
}

const isAbsent = (error) =>
  /^HTTP_40[04]$/.test(error.code) ||
  (error.code === 'RECENTLY_FAILED' && /^HTTP_40[04]$/.test(error.failure?.code ?? ''));

/** The tables a set of types reads, in TABLE_MAP order. */
export function tablesFor(types) {
  const wanted = new Set();
  for (const [table, def] of Object.entries(TABLE_MAP)) {
    if (!types.includes(def.type)) continue;
    wanted.add(table);
    for (const need of def.needs ?? []) wanted.add(need);
  }
  return Object.keys(TABLE_MAP).filter((t) => wanted.has(t));
}

/** Indexes each fetched table's rows by the column its role joins on. */
function indexTable(def, parsed) {
  const rows = def.where ? parsed.rows.filter((r) => def.where(r.values)) : parsed.rows;
  const column = def.key ?? 'ID';
  const index = new Map();
  for (const row of rows) {
    const k = Number(row.values[column]);
    if (def.many) {
      if (!index.has(k)) index.set(k, []);
      index.get(k).push(row);
    } else if (!index.has(k)) index.set(k, row);
  }
  return index;
}

/** { ids, hidden, failed, orphans (rows of key-joined tables naming no record), build(id) } for one type; absent tables are skipped. */
function buildType(type, tables) {
  const defs = Object.entries(TABLE_MAP).filter(([, d]) => d.type === type && !d.lookup);
  const present = defs.filter(([name]) => tables[name]?.index);
  const identities = present.filter(([, d]) => d.identity);
  const ids = new Set();
  const failed = [];
  for (const [name] of identities) {
    for (const [id, row] of tables[name].index) {
      if (Number.isSafeInteger(id)) ids.add(id);
      else failed.push({ id: row.values.ID ?? null, code: 'BAD_ID', table: name });
    }
  }
  const sorted = [...ids].sort((a, b) => a - b);
  const named = present.find(([, d]) => d.named);
  const hidden = named ? sorted.filter((id) => !tables[named[0]].index.has(id)).length : 0;
  const orphans = {};
  for (const [name, d] of present) {
    if (d.identity || d.via) continue;
    orphans[name] = [...tables[name].index.entries()].reduce(
      (n, [k, v]) => n + (ids.has(k) ? 0 : d.many ? v.length : 1),
      0,
    );
  }
  return {
    ids: sorted,
    hidden,
    failed,
    orphans,
    build: (id) => {
      const fields = {};
      const raws = [];
      const lookup = (table, key) => {
        const row = tables[table]?.index?.get(Number(key));
        if (!row) return undefined;
        raws.push(row.raw);
        return row.values;
      };
      let base;
      for (const [name, d] of present) {
        let hit;
        if (d.identity) hit = tables[name].index.get(id);
        else if (d.via) hit = base ? tables[name].index.get(Number(base[d.via])) : undefined;
        else hit = tables[name].index.get(id);
        if (!hit) continue;
        const rows = d.many ? hit : [hit];
        if (d.identity && !base) base = hit.values;
        for (const r of rows) raws.push(r.raw);
        merge(fields, d.fields(d.many ? rows.map((r) => r.values) : hit.values, lookup));
      }
      return { id, type, source: SOURCE, fields, hash: sha256(raws.join('\n')) };
    },
  };
}

const outDirOf = (root, out) => out ?? join(root, 'out', SOURCE);
const readJson = (path) => (existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : null);

function countBy(values) {
  const counts = {};
  for (const v of values) counts[v] = (counts[v] ?? 0) + 1;
  return (
    Object.entries(counts)
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([k, n]) => `${k}:${n}`)
      .join(',') || 'none'
  );
}

/**
 * Runs the DB2 collector. opts: wowRoot, web (tools/web.mjs fetchPage options), root (data/forever), out, product,
 * types, ids ([lo, hi]), max, force, dryRun, maxAgeDays (default 1), log. Resolves { ok, skipped, urls?, manifest? }.
 */
export async function runDb2({
  wowRoot,
  web,
  root = foreverRoot,
  out,
  product = PRODUCT,
  types = TYPES,
  ids,
  max,
  force = false,
  dryRun = false,
  maxAgeDays = 1,
  log = console.log,
}) {
  const started = Date.now();
  const outDir = outDirOf(root, out);
  const manifestPath = join(outDir, 'manifest.json');
  const local = localBuild({ wowRoot, product });
  const tableNames = tablesFor(types);
  if (dryRun) {
    const urls = tableNames.map((t) => tableUrl(t, local.version));
    log(`plan db2 build=${local.version} types=${types.join(',')} tables=${tableNames.length}`);
    for (const url of urls) log(`would fetch ${url}`);
    return { ok: true, skipped: false, urls };
  }
  const previous = readJson(manifestPath);
  const filtered = Boolean(ids || max);
  const finished = (type) => {
    const entry = previous?.types?.[type];
    return (
      entry && !entry.partial && !entry.failed?.length && existsSync(join(outDir, `${type}.jsonl`))
    );
  };
  if (
    !force &&
    !filtered &&
    previous &&
    !buildChanged(local, previous.build) &&
    types.every(finished)
  ) {
    log(
      `skip db2 build=${local.version} unchanged outputs=${types.length} (--force to revalidate)`,
    );
    return { ok: true, skipped: true };
  }

  const build = await currentBuild({ wowRoot, product, web, force });
  if (!build.wago)
    throw Object.assign(
      new Error(
        `wago.tools lists no ${product} build with key ${build.buildKey} (${build.version})`,
      ),
      { code: 'BUILD_NOT_ON_WAGO' },
    );
  const vias = build.via === 'cache' ? [] : [build.via];
  const fetchOpts = {
    ...web,
    raw: true,
    plainOnly: true,
    maxAgeDays: force ? undefined : maxAgeDays,
    force,
  };
  const tables = {};
  const absentTables = [];
  const failedTables = [];
  await Promise.all(
    tableNames.map(async (name) => {
      const url = tableUrl(name, build.version);
      try {
        const page = await fetchPage(url, fetchOpts);
        const parsed = parseCsv(rawBody(page.text));
        tables[name] = {
          via: page.via,
          hash: page.hash,
          rows: parsed.rows.length,
          errors: parsed.errors,
          index: indexTable(TABLE_MAP[name], parsed),
        };
        vias.push(page.via);
        log(
          `fetch ${name} via=${page.via} rows=${parsed.rows.length} badRows=${parsed.errors.length}`,
        );
      } catch (error) {
        if (isAbsent(error)) {
          absentTables.push(name);
          log(`absent ${name} code=${error.code} build=${build.version}`);
        } else {
          failedTables.push({ table: name, code: error.code ?? 'UNKNOWN' });
          log(`failed ${name} code=${error.code ?? 'UNKNOWN'} reason="${error.message}"`);
        }
      }
    }),
  );
  absentTables.sort();
  failedTables.sort((a, b) => a.table.localeCompare(b.table));

  const sameBuild = previous && !buildChanged(build, previous.build);
  const manifest = {
    source: SOURCE,
    build: { product: build.product, version: build.version, buildKey: build.buildKey },
    ranAt: web.now().toISOString(),
    tables: sameBuild ? { ...previous.tables } : {},
    absentTables,
    failedTables,
    types: sameBuild ? { ...previous.types } : {},
  };
  const orphans = {};
  for (const type of types) {
    const typeTables = Object.entries(TABLE_MAP)
      .filter(([, d]) => d.type === type)
      .map(([n]) => n);
    const failedHere = failedTables.filter((f) => tablesFor([type]).includes(f.table));
    if (failedHere.length) {
      manifest.types[type] = {
        expected: null,
        collected: 0,
        missing: [],
        missingCount: 0,
        failed: failedHere.map((f) => ({ id: null, code: f.code })),
        hiddenInClient: 0,
        hash: null,
      };
      log(`done ${type} collected=0/? missing=0 hidden=0 failed=${failedHere.length}`);
      continue;
    }
    const absentHere = typeTables.filter((t) => absentTables.includes(t));
    const t = buildType(type, tables);
    const inRange = ids ? t.ids.filter((id) => id >= ids[0] && id <= ids[1]) : t.ids;
    const chosen = max ? inRange.slice(0, max) : inRange;
    const lines = [];
    const typeVias = typeTables.filter((n) => tables[n]).map((n) => tables[n].via);
    for (const [i, id] of chosen.entries()) {
      lines.push(JSON.stringify(t.build(id)));
      if ((i + 1) % PROGRESS_EVERY === 0)
        log(
          `progress ${type} done=${i + 1}/${inRange.length} via=${countBy(typeVias)} failed=${t.failed.length}`,
        );
    }
    const body = lines.length ? `${lines.join('\n')}\n` : '';
    writeTextAtomic(join(outDir, `${type}.jsonl`), body);
    const collectedSet = new Set(chosen);
    const missing = inRange.filter((id) => !collectedSet.has(id));
    manifest.types[type] = {
      expected: inRange.length,
      collected: chosen.length,
      missing: missing.slice(0, MISSING_CAP),
      missingCount: missing.length,
      failed: t.failed,
      hiddenInClient: t.hidden,
      ...(absentHere.length ? { absent: absentHere } : {}),
      ...(filtered ? { partial: true } : {}),
      hash: sha256(body),
    };
    Object.assign(orphans, t.orphans);
    log(
      `done ${type} collected=${chosen.length}/${inRange.length} missing=${missing.length} hidden=${t.hidden} failed=${t.failed.length}`,
    );
  }
  for (const n of tableNames) {
    if (tables[n])
      manifest.tables[n] = {
        type: TABLE_MAP[n].type,
        url: tableUrl(n, build.version),
        rows: tables[n].rows,
        via: tables[n].via,
        hash: tables[n].hash,
        badRows: tables[n].errors.length,
        ...(n in orphans ? { orphans: orphans[n] } : {}),
      };
    else delete manifest.tables[n];
  }
  manifest.complete =
    TYPES.every(
      (ty) =>
        manifest.types[ty] && !manifest.types[ty].partial && !manifest.types[ty].failed.length,
    ) && !failedTables.length;
  writeJsonAtomic(manifestPath, manifest);
  const requests = vias.filter((v) => v !== 'cache').length;
  log(
    `done db2 build=${build.version} types=${types.length} tables=${tableNames.length} absent=${absentTables.length} failed=${failedTables.length} requests=${requests} via=${countBy(vias)} ms=${Date.now() - started}`,
  );
  return { ok: failedTables.length === 0, skipped: false, manifest };
}

function parseArgs(argv) {
  const flag = (name) => {
    const i = argv.indexOf(name);
    return i >= 0 ? argv[i + 1] : undefined;
  };
  const type = flag('--type');
  const idRange = flag('--ids');
  const types = type ? type.split(',') : TYPES;
  const unknown = types.filter((t) => !TYPES.includes(t));
  if (unknown.length)
    throw Object.assign(
      new Error(`unknown --type ${unknown.join(',')}; db2 has ${TYPES.join(',')}`),
      { code: 'USAGE' },
    );
  const ids = idRange ? idRange.split('-').map(Number) : undefined;
  if (ids && (ids.length !== 2 || ids.some((n) => !Number.isInteger(n))))
    throw Object.assign(new Error('--ids takes a-b'), { code: 'USAGE' });
  return {
    types,
    ids,
    max: flag('--max') ? Number(flag('--max')) : undefined,
    out: flag('--out'),
    product: flag('--product'),
    dryRun: argv.includes('--dry-run'),
    force: argv.includes('--force'),
  };
}

if (import.meta.main) {
  const argv = process.argv.slice(2);
  try {
    const config = readConfig(argv);
    const args = parseArgs(argv);
    const result = await runDb2({
      ...args,
      product: args.product ?? config.foreverProduct ?? PRODUCT,
      wowRoot: config.wowRoot,
      web: liveOptions(config),
    });
    if (!result.ok) process.exitCode = 1;
  } catch (error) {
    console.error(`db2 failed code=${error.code ?? 'UNKNOWN'} reason="${error.message}"`);
    process.exitCode = 1;
  }
}
