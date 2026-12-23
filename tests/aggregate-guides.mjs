import { aggregateGuides } from '../tools/route-audit.mjs';

const read = {};

export const guidesOf = (faction) => (read[faction] ??= aggregateGuides(faction));
