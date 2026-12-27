const HEADER = /^\d{4}-\d\d-\d\dT\S+ (\S+) (.*)$/;
const FAILED = /\bfailed\b|\bexit=[1-9]|^could not read /;
const RELATED = {
  build: ["vendor", "route", "plan", "aggregate"],
  data: ["plan", "route", "aggregate"],
};
const BODY_LINES = 10;
const SECTIONS_PER_STEP = 3;

function sectionsOf(lines) {
  const sections = [];
  for (const [at, line] of lines.entries()) {
    const header = HEADER.exec(line);
    if (header)
      sections.push({
        at,
        step: header[1],
        failed: FAILED.test(header[2]),
        header: line,
        body: [],
      });
    else sections.at(-1)?.body.push(line);
  }
  return sections;
}

function sectionsOfStep(sections, step) {
  const own = sections.filter((s) => s.step === step);
  const failed = sections.filter(
    (s) => s.failed && (s.step === step || RELATED[step]?.includes(s.step)),
  );
  const told = failed.some((s) => s.body.length) ? null : own.findLast((s) => s.body.length);
  return [...(told ? [told] : []), ...failed.slice(-SECTIONS_PER_STEP)];
}

export function failedStepLines(lines, steps, tailLines) {
  const sections = sectionsOf(lines);
  const tailStart = lines.length - tailLines;
  const wanted = new Set(steps.flatMap((step) => sectionsOfStep(sections, step)));
  return sections
    .filter((s) => wanted.has(s) && s.at < tailStart)
    .flatMap(({ header, body }) => [
      header,
      ...(body.length > BODY_LINES ? ["  ..."] : []),
      ...body.slice(-BODY_LINES),
    ]);
}
