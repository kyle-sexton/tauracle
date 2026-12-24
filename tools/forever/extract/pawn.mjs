import { existsSync } from "node:fs";
import { join } from "node:path";

import { readPawnScales } from "../../vendor.mjs";
import { tocVersion } from "./lib.mjs";

export const SOURCE = "pawn";

export const scaleId = (classId, spec) => classId * 100 + spec;

export const scaleRecords = (scales) =>
  scales.map((s) => ({
    id: scaleId(s.class, s.spec),
    fields: {
      classes: 2 ** (s.class - 1),
      extra: { classId: s.class, spec: s.spec, weights: s.weights },
    },
  }));

export async function extract(addonsDir) {
  const root = join(addonsDir, "Pawn");
  if (!existsSync(join(root, "ClassicHawsJon.lua"))) return { build: null, byType: {} };
  const build = tocVersion(join(root, "Pawn.toc"));
  return { build, byType: { scale: scaleRecords(await readPawnScales(addonsDir)) } };
}
