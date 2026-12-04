// RestedXP's .acceptmultiple and .reputation as tools/route.mjs compiles them, with the meaning RXPGuides functions.lua
// gives them: acceptmultiple = daily, one accept done once any listed quest is taken; reputation without its skip
// argument is a goal, with it a guard that hides the step once the standing is reached (or, with `<`, until it is).
// Standings follow RXPGuides DB/shared.lua repStandingID (friendly 5, honored 6, revered 7).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { compileGuideText, compileRoutes } from '../tools/route.mjs';

const step = (line) => {
  const { guide, report } = compileGuideText(['#name 55-60 Test', 'step', `    ${line}`].join('\n'));
  const { elements, guards } = guide.steps[0];
  return { elements, guards, ignored: report.ignored, unknown: report.unknown };
};

const FORMS = [
  {
    line: ".acceptmultiple 8962,8963,8964,8965 >>Accept Components of Importance",
    elements: [{ kind: 'acceptany', questIds: [8962, 8963, 8964, 8965], text: 'Accept Components of Importance' }], guards: [],
  },
  {
    line: '.acceptmultiple 44140,40815 >>Accept From Within << DemonHunter',
    elements: [{ kind: 'acceptany', questIds: [44140, 40815], text: 'Accept From Within', filter: 'DemonHunter' }], guards: [],
  },
  { line: '.acceptmultiple 5091,5090', elements: [{ kind: 'acceptany', questIds: [5091, 5090] }], guards: [] },
  { line: '.acceptmultiple', elements: [], guards: [], ignored: { acceptmultiple: 1 } },
  {
    line: '.reputation 529,honored >>|cRXP_WARN_Get an honored reputation with the Argent Dawn|r',
    elements: [{ kind: 'text', text: 'Get an honored reputation with the Argent Dawn' }], guards: [],
  },
  { line: '.reputation 2587,friendly << Horde', elements: [{ kind: 'text', text: 'reputation', filter: 'Horde' }], guards: [] },
  {
    line: '.reputation 529,revered,>0,1 --Below Revered AD',
    elements: [], guards: [{ kind: 'belowreputation', factionId: 529, standing: 7 }],
  },
  { line: '.reputation 1119,honored,<0,1', elements: [], guards: [{ kind: 'minreputation', factionId: 1119, standing: 6 }] },
  {
    line: '.reputation 1119,honored,<-500,1',
    elements: [], guards: [{ kind: 'minreputation', factionId: 1119, standing: 6, value: -500 }],
  },
  { line: '.reputation 529,adored >>Get adored', elements: [], guards: [], ignored: { reputation: 1 } },
];

for (const c of FORMS) {
  test(`route directive: ${c.line}`, () => {
    const got = step(c.line);
    assert.deepEqual({ elements: got.elements, guards: got.guards }, { elements: c.elements, guards: c.guards });
    assert.deepEqual(got.ignored, c.ignored ?? {});
    assert.deepEqual(got.unknown, {});
  });
}

const register = (lines) => ['RXPGuides.RegisterGuide([[', ...lines, ']])', ''].join('\n');

test('a guide RestedXP tags with #guideKind (an endgame gear-set guide) stays off the leveling route, its directives unread', (t) => {
  const rxp = mkdtempSync(join(tmpdir(), 'taur-rxp-kind-'));
  t.after(() => rmSync(rxp, { recursive: true, force: true }));
  mkdirSync(join(rxp, 'Guides', 'forever'), { recursive: true });
  writeFileSync(join(rxp, 'RXPGuides.toc'), '## Version: v4.11.42\n');
  writeFileSync(join(rxp, 'Guides', 'GuideList-forever.xml'),
    '<Ui>\n<Script file="Guides/forever/Leveling.lua"/>\n<Script file="Guides/forever/Forever-0.5.lua"/>\n</Ui>\n');
  writeFileSync(join(rxp, 'Guides', 'forever', 'Leveling.lua'), register(['#name 1-6 Mulgore', 'step', '    .accept 747']));
  writeFileSync(join(rxp, 'Guides', 'forever', 'Forever-0.5.lua'), register([
    '#group RestedXP Endgame Guides', '#name Part 1: Bracers', '#guideKind gearset', 'step', '    .accept 8960', '    .blorp 1',
  ]));
  const { guides, report } = compileRoutes(rxp);
  assert.deepEqual(guides.map((g) => g.name), ['1-6 Mulgore']);
  assert.deepEqual(report.notLeveling, { gearset: 1 });
  assert.deepEqual(report.unknown, {});
});
