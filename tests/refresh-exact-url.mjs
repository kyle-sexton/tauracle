export const hasExactUrl = (text, target) => {
  const expected = new URL(target).href;
  return [...text.matchAll(/https?:\/\/[^\s)>\]"']+/g)].some(([raw]) => {
    try {
      return new URL(raw).href === expected;
    } catch {
      return false;
    }
  });
};
