const outliveClosedOutput = () => {};
process.stdout.on("error", outliveClosedOutput);

export const printLine = (line) => process.stdout.write(`${line}\n`);
