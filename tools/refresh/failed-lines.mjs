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
  for (const line of lines) {
    const header = HEADER.exec(line);
    if (header)
      sections.push({
        step: header[1],
        failed: FAILED.test(header[2]),
        header: line,
        body: [],
      });
    else sections.at(-1)?.body.push(line);
  }
  return sections;
}

const failuresOf = (sections, step) =>
  sections
    .filter((s) => s.failed && (s.step === step || RELATED[step]?.includes(s.step)))
    .slice(-SECTIONS_PER_STEP);

export function failedStepLines(lines, steps, tailLines) {
  const tailStart = Math.max(0, lines.length - tailLines);
  const sections = sectionsOf(lines.slice(0, tailStart));
  const wanted = new Set(steps.flatMap((step) => failuresOf(sections, step)));
  return sections
    .filter((s) => wanted.has(s))
    .flatMap(({ header, body }) => [
      header,
      ...(body.length > BODY_LINES ? ["  ..."] : []),
      ...body.slice(-BODY_LINES),
    ]);
}
