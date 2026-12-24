export const unknownNames = (file, source, { pattern, isKnown, problem }) =>
  source.split("\n").flatMap((line, i) =>
    [...line.matchAll(pattern)]
      .map((m) => m.at(-1))
      .filter((name) => !isKnown(name))
      .map((name) => `${file}:${i + 1}: ${problem(name)}`),
  );
