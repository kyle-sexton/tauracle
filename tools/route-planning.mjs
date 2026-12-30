export const questOf = (step) => step.elements[0]?.questId;

const ORDER = { accept: 0, complete: 1, turnin: 2 };
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

export function levelGaps(guides, from, to) {
  const missing = [];
  for (let level = from; level <= to; level += 1)
    if (!guides.some((g) => g.from <= level && level <= g.to)) missing.push(level);
  if (!missing.length) return "none";
  const ranges = [];
  for (const level of missing) {
    const last = ranges.at(-1);
    if (last && last[1] === level - 1) last[1] = level;
    else ranges.push([level, level]);
  }
  return ranges.map(([a, b]) => (a === b ? `${a}` : `${a}-${b}`)).join(",");
}

function nearest(points, from, home, continentOf = () => undefined) {
  let best = null;
  let bestDistance = Number.POSITIVE_INFINITY;
  const side = continentOf(home);
  for (const p of points) {
    const d =
      from && p.uiMapId === from.uiMapId
        ? distance(p, from)
        : p.uiMapId === home
          ? 10
          : side !== undefined && continentOf(p.uiMapId) === side
            ? 10.5
            : 11;
    if (d < bestDistance) [best, bestDistance] = [p, d];
  }
  return [best, bestDistance];
}

function buildQuestTasks(q, inZone) {
  const tasks = [];
  const pre = [...(q.preQuestGroup ?? []), ...(q.preQuestSingle ?? []).slice(0, 1)]
    .filter((p) => inZone.has(p))
    .map((p) => `turnin:${p}`);
  tasks.push({ key: `accept:${q.id}`, kind: "accept", quest: q, points: q.starts, after: pre });
  const work = (q.objectives ?? []).map((o, i) => [o, i + 1]).filter(([o]) => !o.onAccept);
  const items = (o, index) =>
    o.kind === "object"
      ? work
          .filter(([w, i]) => w.kind === "item" && i < index)
          .map(([, i]) => `complete:${q.id}:${i}`)
      : [];
  for (const [o, index] of work)
    tasks.push({
      key: `complete:${q.id}:${index}`,
      kind: "complete",
      quest: q,
      objective: o,
      index,
      points: o.points,
      after: [`accept:${q.id}`, ...items(o, index)],
    });
  tasks.push({
    key: `turnin:${q.id}`,
    kind: "turnin",
    quest: q,
    points: q.ends,
    after: [`accept:${q.id}`, ...work.map(([, index]) => `complete:${q.id}:${index}`)],
  });
  return tasks;
}

function pickNearestTask(candidates, at, home, continentOf) {
  let pick = null;
  let pickDistance = Number.POSITIVE_INFINITY;
  for (const t of candidates) {
    const placed = t.points.filter((p) => p.x >= 0 && p.y >= 0);
    const [point, d] = placed.length ? nearest(placed, at, home, continentOf) : [null, 0];
    if (d < pickDistance) [pick, pickDistance] = [{ task: t, point }, d];
  }
  return pick;
}

export function orderTasks(quests, start, home, continentOf) {
  const inZone = new Set(quests.map((q) => q.id));
  let left = quests.flatMap((q) => buildQuestTasks(q, inZone));
  const done = new Set();
  const out = [];
  let at = start;
  while (left.length) {
    const open = left.filter((t) => t.after.every((k) => done.has(k)));
    const pick = pickNearestTask(open.length ? open : left, at, home, continentOf);
    out.push(pick);
    done.add(pick.task.key);
    at = pick.point ?? at;
    left = left.filter((t) => t !== pick.task);
  }
  return out;
}

function keepQuestOrder(guides, rank, proposed) {
  const at = new Map();
  guides.forEach((g, gi) => {
    g.steps.forEach((s) => {
      at.set(s, gi);
    });
  });
  const byQuest = new Map();
  for (const s of at.keys())
    if (questOf(s) !== undefined) byQuest.set(questOf(s), [...(byQuest.get(questOf(s)) ?? []), s]);
  for (const list of byQuest.values()) {
    list.sort((a, b) => rank.get(a) - rank.get(b));
    let ceiling = Number.POSITIVE_INFINITY;
    for (let i = list.length - 1; i >= 0; i -= 1) {
      const s = list[i];
      if (proposed.has(s) && guides[proposed.get(s)].from > ceiling) proposed.delete(s);
      ceiling = Math.min(ceiling, guides[proposed.get(s) ?? at.get(s)].from);
    }
  }
  return proposed;
}

export function carryAcross(guides, continentOf, rank, grouped = () => false) {
  const proposed = new Map();
  guides.forEach((g, gi) => {
    const home = continentOf(g.uiMapId);
    const later = (h, hi, step) =>
      hi !== gi && h.from >= g.from && (grouped(step) || h.steps.some((s) => !grouped(s)));
    for (const step of g.steps) {
      const side = step.point && continentOf(step.point.uiMapId);
      if (home === undefined || side === undefined || side === home) continue;
      const t = [
        guides.findIndex((h, hi) => later(h, hi, step) && h.uiMapId === step.point.uiMapId),
        guides.findIndex((h, hi) => later(h, hi, step) && continentOf(h.uiMapId) === side),
      ]
        .filter((i) => i >= 0)
        .sort((a, b) => guides[a].from - guides[b].from)[0];
      if (t !== undefined) proposed.set(step, t);
    }
  });
  keepQuestOrder(guides, rank, proposed);
  const moves = guides.map(() => []);
  for (const g of guides) {
    g.steps = g.steps.filter((step) => {
      if (!proposed.has(step)) return true;
      moves[proposed.get(step)].push(step);
      return false;
    });
  }
  guides.forEach((g, gi) => {
    if (moves[gi].length) g.steps = [...moves[gi], ...g.steps];
  });
  return proposed.size;
}

export function unopened(guides) {
  const steps = guides.flatMap((g) => g.steps);
  const turned = new Set(steps.filter((s) => s.elements[0]?.kind === "turnin").map(questOf));
  const out = [];
  for (const s of steps) {
    if (s.elements[0]?.kind !== "accept") continue;
    const needs = (s.guards ?? []).flatMap((g) =>
      g.kind === "isQuestTurnedIn" && !turned.has(g.questId)
        ? [g.questId]
        : g.kind === "anyTurnedIn" && !g.questIds.some((q) => turned.has(q))
          ? g.questIds
          : [],
    );
    if (needs.length) out.push({ questId: questOf(s), needs });
  }
  return out;
}

export function questOrderFaults(guides) {
  const seen = new Map();
  const faults = [];
  guides.forEach((g, gi) => {
    g.steps.forEach((step, si) => {
      for (const e of step.elements) {
        if (e.questId === undefined || ORDER[e.kind] === undefined) continue;
        seen.set(e.questId, [
          ...(seen.get(e.questId) ?? []),
          { kind: e.kind, from: g.from, gi, step: si + 1, guide: g.name },
        ]);
      }
    });
  });
  for (const [questId, list] of seen) {
    for (const a of list) {
      for (const b of list) {
        if (
          ORDER[a.kind] < ORDER[b.kind] &&
          (b.from < a.from || (b.gi === a.gi && b.step < a.step))
        ) {
          faults.push({
            questId,
            element: b.kind,
            guide: b.guide,
            step: b.step,
            after: { element: a.kind, guide: a.guide, step: a.step },
          });
        }
      }
    }
  }
  return faults;
}

function nearestOtherYards(spot, spots) {
  let yards = Number.POSITIVE_INFINITY;
  for (const o of spots) {
    if (o.id !== spot.id && o.at?.inst === spot.at.inst)
      yards = Math.min(yards, Math.hypot(o.at.x - spot.at.x, o.at.y - spot.at.y));
  }
  return yards;
}

export function grindCost(tasks, { frames, model, levelOf, band }) {
  const spots = tasks.map(({ task, point }) => ({
    id: task.quest.id,
    talk: task.kind !== "complete",
    at: point && frames.toWorld(point.uiMapId, point.x, point.y),
  }));
  const added = new Map();
  for (const s of spots) {
    let seconds = s.talk ? model.talkSeconds : 0;
    if (s.at) {
      const yards = nearestOtherYards(s, spots);
      seconds += Number.isFinite(yards) ? (2 * yards) / model.walkSpeed : model.crossingSeconds;
    }
    added.set(s.id, (added.get(s.id) ?? 0) + seconds);
  }
  const out = new Map();
  for (const {
    task: { quest },
  } of tasks) {
    const level = Math.min(band.to, Math.max(band.from, levelOf(quest) || band.from));
    out.set(quest.id, (model.grind.get(level) * added.get(quest.id)) / 3600);
  }
  return out;
}

export function tripCost(tasks, { frames, model, level }) {
  let seconds = model.entrySeconds;
  let at = null;
  for (const { task, point } of tasks) {
    if (task.kind !== "complete") seconds += model.talkSeconds;
    const w = point && frames.toWorld(point.uiMapId, point.x, point.y);
    if (!w) continue;
    if (at)
      seconds +=
        at.inst === w.inst
          ? Math.hypot(at.x - w.x, at.y - w.y) / model.walkSpeed
          : model.crossingSeconds;
    at = w;
  }
  return (model.grind.get(level) * seconds) / 3600;
}

export const startOfBandQuests = (quests, uiMapId) => {
  const first = [...quests].sort((a, b) => a.level - b.level || a.id - b.id)[0];
  return [
    ...first.starts,
    ...(first.objectives ?? []).flatMap((o) => o.points ?? []),
    ...first.ends,
  ].find((p) => p.uiMapId === uiMapId);
};
