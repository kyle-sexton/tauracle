import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";

function intercept(t, name, failureOf) {
  const real = fs[name];
  const mocked = t.mock.method(fs, name, (...args) => {
    const code = failureOf(...args);
    if (code) throw Object.assign(new Error(`${code}: ${name} ${args[0]}`), { code });
    return real(...args);
  });
  syncBuiltinESMExports();
  t.after(() => {
    mocked.mock.restore();
    syncBuiltinESMExports();
  });
}

export function failRenames(t, codeOf) {
  const attempts = new Map();
  intercept(t, "renameSync", (_from, to) => {
    attempts.set(to, (attempts.get(to) ?? 0) + 1);
    return codeOf(to, attempts.get(to));
  });
}

export const failRename = (t, to, meanwhile = () => {}) =>
  failRenames(t, (path) => {
    if (path !== to) return null;
    meanwhile();
    return "EIO";
  });

export const failRemoves = (t, codeOf) => intercept(t, "rmSync", codeOf);
