// The pieces of a stream in the order of their time, without two at the same place
export const EDGE = 0.004; // s, less than any picture is seen

// A new one takes the place of those that begin within it, as another quality does. One that begins before it stays, up to there: a site may say that a piece ends a picture later than it does
export function place(parts, part) {
  const at = parts.findLastIndex((p) => p.start < part.start - EDGE) + 1;
  const before = parts[at - 1];
  if (before?.end > part.start) before.end = part.start;
  let next = at;
  while (next < parts.length && parts[next].start < part.end - EDGE) ++next;
  parts.splice(at, next - at, part);
}
