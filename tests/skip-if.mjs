import { existsSync } from "node:fs";

export const skipIf = (skip, timeout) => (timeout === undefined ? { skip } : { skip, timeout });

export const missingFiles = (paths, hint) => {
  const missing = paths.filter((f) => !existsSync(f));
  return missing.length > 0 && `missing ${missing.join(", ")}${hint ? ` (${hint})` : ""}`;
};
