const P = (uiMapId, x, y) => ({ uiMapId, x, y });

const VALUES = {
  objectives: [
    [{ kind: "item", id: 1, name: "a", count: 1 }],
    [{ kind: "item", id: 2, name: "b" }],
    [{ kind: "item", id: 1, name: "a", count: 2 }],
  ],
  location: [[P(1, 0.5, 0.5)], [P(1, 0.9, 0.5)], [P(1, 0.51, 0.5)]],
  itemSource: [
    [{ kind: "npc", id: 1 }],
    [{ kind: "npc", id: 2 }],
    [
      { kind: "npc", id: 1 },
      { kind: "npc", id: 2 },
    ],
  ],
  start: [
    { kind: "npc", id: 7, points: [P(1450, 0.8, 0.4)] },
    { kind: null, id: null, points: [P(1450, 0.36, 0.4)] },
    { kind: "npc", id: 8, points: [P(1450, 0.36, 0.4)] },
  ],
};
VALUES.end = VALUES.start;

const GAME_OBJECTIVES = [
  [{ kind: "item", id: null, name: "a", count: 1 }],
  [{ kind: "item", id: null, name: "b", count: null }],
  [{ kind: "item", id: null, name: "a", count: 2 }],
];

const FIELDS = {
  objectives: ["game", "wowhead", "questie"],
  "location:item:1": ["learned", "game", "wowhead", "questie"],
  "itemSource:1": ["learned", "game", "wowhead", "questie"],
  start: ["game", "wowhead", "questie", "foreverdb"],
  end: ["wowhead", "questie", "foreverdb"],
};

const cite = (source) =>
  source === "wowhead" || source === "foreverdb"
    ? { url: `https://src/${source}` }
    : { file: `src/${source}` };

/** [{ name, field, candidates }]: every combination of sources and values per quest field, in a fixed order. */
export function decideCases() {
  const cases = [];
  for (const [field, sources] of Object.entries(FIELDS)) {
    const kind = field.split(":")[0];
    const total = 4 ** sources.length;
    for (let n = 0; n < total; n += 1) {
      const picks = sources.map((_s, i) => Math.floor(n / 4 ** i) % 4);
      const seenFlags =
        sources.includes("foreverdb") && picks[sources.indexOf("foreverdb")]
          ? [true, false, null]
          : [undefined];
      for (const seen of seenFlags) {
        const candidates = {};
        sources.forEach((s, i) => {
          if (!picks[i]) return;
          const pool = s === "game" && kind === "objectives" ? GAME_OBJECTIVES : VALUES[kind];
          candidates[s] = {
            value: pool[picks[i] - 1],
            ...cite(s),
            checkedAt: "t",
            ...(s === "foreverdb" ? { seen } : {}),
          };
        });
        cases.push({
          name: `${field} ${picks.join("")}${seen === undefined ? "" : ` seen=${seen}`}`,
          field,
          candidates,
        });
      }
    }
  }
  return cases;
}

/** One case's decide() result as a line: winner|disagree|override source and others|tie-break. */
export function decideLine(d) {
  if (!d) return "none";
  const override = d.override
    ? `${d.override.source}:${Object.keys(d.override.others).join(",")}:${d.override.url ?? d.override.file}`
    : "-";
  return `${d.winner}|${d.disagree.join(",")}|${override}|${d.tieBreak ?? ""}`;
}
