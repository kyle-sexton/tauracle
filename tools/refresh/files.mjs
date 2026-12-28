import { rmSync } from "node:fs";

export const BUSY_MS = 5000;

export const remove = (path) =>
  rmSync(path, {
    recursive: true,
    force: true,
    maxRetries: 10,
    retryDelay: 100,
  });
