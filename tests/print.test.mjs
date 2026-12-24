import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { test } from "node:test";

const PRINT = new URL("../tools/print.mjs", import.meta.url).href;
const PRINT_AFTER_CLOSE = `
  const { printLine } = await import('${PRINT}');
  printLine('first');
  process.stdin.once('data', () => {
    printLine('late');
    setTimeout(() => process.exit(0), 200);
  });
`;

test("a program whose reader closed the output runs on to its end", async () => {
  const child = spawn(process.execPath, ["--input-type=module", "-e", PRINT_AFTER_CLOSE]);
  const [first] = await once(child.stdout, "data");
  child.stdout.destroy();
  await once(child.stdout, "close");
  child.stdin.write("go");
  const [code] = await once(child, "exit");
  assert.deepEqual([String(first), code], ["first\n", 0]);
});
