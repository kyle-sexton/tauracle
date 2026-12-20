import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { questiePolicy, readRXPTrainerList } from '../vendor.mjs';
import { HEADER, luaLiteral } from './literal.mjs';

export async function readPolicy(addonsDir) {
  const questie = join(addonsDir, 'Questie');
  const rxp = join(addonsDir, 'RXPGuides');
  const hasQuestie = existsSync(
    join(questie, 'Database', 'Corrections', 'QuestieQuestBlacklist.lua'),
  );
  const list = await readRXPTrainerList(rxp);
  if (!hasQuestie && !list) return null;
  return {
    questie: hasQuestie ? await questiePolicy(questie) : null,
    trainerList: list,
    licences: [
      ...(hasQuestie ? [join(questie, 'LICENSE.md')] : []),
      ...(list ? [join(rxp, 'LICENSE')] : []),
    ],
  };
}

export function compilePolicy({ questie = null, trainerList = null, licences = [] }) {
  const rxpTrainer = {};
  for (const [key, levels] of Object.entries(trainerList ?? {})) {
    const ids = {};
    for (const spells of Object.values(levels)) for (const id of spells) ids[id] = true;
    rxpTrainer[key] = ids;
  }
  return {
    rows: [...(questie ? ['questie'] : []), ...Object.keys(rxpTrainer)],
    skipped: 0,
    questie,
    rxpTrainer,
    licences,
  };
}

export function renderPolicyLua(_rows, { questie, rxpTrainer }) {
  return [
    HEADER,
    "-- questie = Questie's hidden quests, quest tags, auto-deny lists and townsfolk supplies, evaluated as the Forever client;",
    "-- rxpTrainer[CLASS][spellId] = true for each spell RestedXP's Forever trainer list recommends.",
    'TauracleData.policy = {',
    ...(questie ? [`questie=${luaLiteral(questie)},`] : []),
    `rxpTrainer=${luaLiteral(rxpTrainer)},`,
    '}',
    '',
  ].join('\n');
}

export const policy = {
  name: 'policy',
  file: 'Policy.lua',
  build: async ({ addonsDir }) => {
    const input = addonsDir && (await readPolicy(addonsDir));
    return input ? compilePolicy(input) : null;
  },
  render: renderPolicyLua,
};
