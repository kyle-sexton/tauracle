export const skipIf = (skip, timeout) => (timeout === undefined ? { skip } : { skip, timeout });
