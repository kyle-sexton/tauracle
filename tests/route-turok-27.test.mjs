// Turok's case end to end on the real Horde route (owner decisions D47-D49, D51). Turok is a level-27 Tauren druid
// whose quest log (tests/fixtures/route/turok-27-questlog.json, his saved questLog) stands at 17-22 #268, "Talk to
// Muglash" (accept 6641 Vorsha the Lasher, an escort). In the done set, quests the chain names before the mark and not
// in the log count as done (UNVERIFIED), and 6562, 6564, 6921, 6922 were turned in. Gray is Rules.IsGray's level rule
// with the game's green range at 27 (7: QuestieLib 27 - floor(27 / 10) - 5 = 20, gray below it); experience is Rules.Xp
// over QuestieDB's Forever QuestXP table. For Realign, 6562 Trouble in the Deeps is put back in the log ready to hand
// in and the mark at 26-30 #123, from where Realign sends him back for its 440 xp. The compiled route, quest dump and
// QuestieDB copy are machine-local (git-ignored): the test is skipped without them.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = join(root, 'addon/Tauracle_RouteHorde/Route.lua');
const questDir = join(root, 'data/quests/Horde');
const xpFile = join(root, 'addon/Tauracle_QuestieDB/support/Forever/QuestXP/xpDB-classic.lua');
const missing = [routeFile, questDir, xpFile].filter((f) => !existsSync(f));

const MARK = '17-22 Stonetalon/Barrens/Ashenvale#268';
const BEFORE = '26-30 Ashenvale / Thousand Needles#123';

const WALK = String.raw`
local P, R = __addon_ns.RoutePort, __addon_ns.QuestRules
local levels, xp, inLog, complete = __levels, __xp, {}, {}
for _, q in ipairs(__log) do inLog[q.id], complete[q.id] = true, q.complete == true end
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 27, game = "FOREVER", variant = "standard", mark = { id = __mark } }
local steps = P.Chain(__route.guides, ctx)
local markPos = P.Find(steps, __mark)
local done = {}
for i = 1, markPos - 1 do
  for _, e in ipairs(steps[i].elements) do if e.questId and not inLog[e.questId] then done[e.questId] = true end end
end
for _, q in ipairs({ 6562, 6564, 6921, 6922 }) do done[q] = true end
done[6641] = nil
local function worth(q) local r = xp[q] return r and R.Xp(r[2], r[1], 27, 60) or 0 end
local st = { Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end, Objective = function() return false end, Level = function() return 27 end,
  Xp = function() return 1000, 36000 end, Gray = function(_, q) return R.IsGray(q, levels[q], 27, 7) end,
  Worth = function(_, q) return worth(q) end, QuestLevel = function(_, q) return levels[q] end }
__out = { upcoming = {} }
for _, u in ipairs(P.Upcoming(steps, ctx, st, 25)) do
  local open = {}
  for _, e in ipairs(u.step.elements) do
    if e.questId and P.Element(e, ctx, st) == "open" then
      open[#open + 1] = { kind = e.kind, questId = e.questId, level = levels[e.questId], gray = st:Gray(e.questId) }
    end
  end
  __out.upcoming[#__out.upcoming + 1] = { id = u.step.id, guide = u.step.guide, open = open }
end
local s268 = steps[markPos]
local giver
for _, e in ipairs(s268.elements) do if e.kind == "target" then giver = giver or e.name end end
local after = P.Upcoming(steps, ctx, st, 2)[2]
__out.absent = P.MayBeAbsent(s268, s268.elements[1], __flags, nil)
__out.meanwhile = P.Meanwhile(s268, after.step, giver, __out.absent, after.step.text).reason
inLog[6562], complete[6562], done[6562] = true, true, nil
local from = P.Find(steps, __before)
local look = { greenRange = 7, level = function(q) return levels[q] end }
local old = P.Realign(steps, ctx, st, look)
look.xp, look.from, look.least = worth, from, R.LOW_SHARE * 36000
local new, landed, why = P.Realign(steps, ctx, st, look)
__out.realign = { from = from, old = old, oldId = steps[old].id, new = new, newId = landed and landed.id, why = why, least = look.least,
  w6562 = worth(6562) }
`;

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

test(
  'route: Turok (27) at Muglash, the overnight audit case',
  skipIf(missing.length ? `missing ${missing.join(', ')}` : false),
  async (t) => {
    t.diagnostic(`real data: ${[routeFile, questDir, xpFile].join(', ')}`);
    const Q = {};
    for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
      for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? [])
        Q[q.id] ??= q;
    }
    const XP = {};
    for (const m of readFileSync(xpFile, 'utf8').matchAll(/\[(\d+)\] = \{(\d+), (\d+)\}/g))
      XP[m[1]] = [Number(m[2]), Number(m[3])];
    const log = JSON.parse(
      readFileSync(join(root, 'tests/fixtures/route/turok-27-questlog.json'), 'utf8'),
    ).quests;
    const lua = await createEngine();
    let out;
    try {
      await lua.doString(
        '__addon_ns = { ClientApi = { QuestGreenRange = function() return 7 end } }',
      );
      for (const f of [
        'Core/Boot.lua',
        'Features/Route/Filter.lua',
        'Features/Route/Port.lua',
        'Features/Quests/Rules.lua',
      ]) {
        lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
        await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
      }
      lua.global.set('__src', readFileSync(routeFile, 'utf8'));
      await lua.doString(
        'local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute; __src = nil',
      );
      await lua.doString(
        `__levels = ${toLua(Object.fromEntries(Object.entries(Q).map(([k, q]) => [k, q.level])))}`,
      );
      await lua.doString(`__xp = ${toLua(XP)}`);
      await lua.doString(`__log = ${toLua(log.map((q) => ({ id: q.id, complete: q.complete })))}`);
      await lua.doString(`__flags = { flags = ${Q[6641].flags}, special = ${Q[6641].special} }`);
      await lua.doString(`__mark, __before = ${JSON.stringify(MARK)}, ${JSON.stringify(BEFORE)}`);
      await lua.doString(WALK);
      out = await globalAsJson(lua, '__out');
    } finally {
      lua.global.close();
    }
    const steps = out.upcoming;
    const show = (s) =>
      `${s.id} ${s.open.map((e) => `${e.kind}:${e.questId}[${e.level}]`).join(',')}`;
    t.diagnostic(`walk: ${steps.map(show).join(' | ')}`);
    t.diagnostic(
      `realign: mark at ${out.realign.from}; before D48 ${out.realign.oldId}; now ${out.realign.newId} (${out.realign.why})`,
    );
    t.diagnostic(`frame: ${out.meanwhile}`);

    assert.equal(out.absent, 'escort', 'Vorsha the Lasher is an escort by its QuestieDB flags');
    assert.match(
      out.meanwhile,
      /^Muglash is not here \(escort under way or respawning\)\. Meanwhile: /,
    );
    assert.equal(steps[0].id, MARK, "the mark stays on Muglash's step");
    for (const s of steps)
      for (const e of s.open) assert.ok(!e.gray, `${s.id}: gray ${e.kind} of ${e.questId}`);
    const logged = new Set(log.map((q) => q.id));
    for (const q of [878, 899, 6563]) {
      assert.ok(logged.has(q), `${q} is in his log`);
      assert.ok(
        steps.some((s) => s.open.some((e) => e.questId === q && e.kind !== 'accept')),
        `the walk keeps ${q} from his log`,
      );
    }

    assert.ok(
      out.realign.old < out.realign.from,
      `without D48 Realign goes back before the mark (${out.realign.oldId})`,
    );
    assert.ok(
      out.realign.w6562 < out.realign.least,
      `Trouble in the Deeps pays ${out.realign.w6562}, under ${out.realign.least}`,
    );
    assert.ok(
      out.realign.new >= out.realign.from,
      `Realign stays at or after the mark (${out.realign.newId})`,
    );
    assert.equal(out.realign.why, 'log');

    await t.test(
      'after Muglash the walk passes red 17-22 #335 and goes on in RestedXP order (D51)',
      () => {
        assert.equal(steps[1].id, '20-23 Stonetalon / The Barrens#119');
        assert.ok(
          !steps.some((s) => s.id === '17-22 Stonetalon/Barrens/Ashenvale#335'),
          "Sovik's step is passed",
        );
        for (const s of steps)
          for (const e of s.open)
            if (e.kind === 'accept')
              assert.ok(e.level <= 30, `${s.id}: red accept of ${e.questId} [${e.level}]`);
        assert.ok(
          steps.some((s) =>
            s.open.some((e) => e.kind === 'accept' && e.level >= 20 && e.level <= 26),
          ),
          'green accepts stay',
        );
      },
    );
  },
);
