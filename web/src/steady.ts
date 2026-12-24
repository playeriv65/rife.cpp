// What is lost when a film comes as pictures of a tab: at which even times its frames were, and where in the tab it is. Nothing here knows a browser.

// The film's frames were shown at pictures of the screen, 24 per second after 33 and 50 ms in turn. Counted out over some seconds they give the rate, and with it the even times
export class Beat {
  private static readonly SPAN = 48; // frames
  private static readonly LEAN = 0.05;
  private seen: number[] = []; // ms
  private even = 0;
  private odd = 0; // frames that came too soon, of late
  gap?: number; // ms between two frames of the film

  // at: ms, when a new frame was shown. Returns the even time. more: other things than the film change too; then undefined if it comes too soon to be a frame of the film
  told(at: number, more = false): number | undefined {
    const { seen, gap } = this;
    const last = seen[seen.length - 1];
    if (last === undefined || at <= last || at - last > 500) {
      this.seen = [at]; // the beginning, or a pause
      return (this.even = at);
    }
    if (more && gap && seen.length > 8 && at - last < 0.6 * gap) {
      if (++this.odd < 4) return undefined;
      [this.seen, this.odd] = [[at], 0]; // so many of them: the film is faster than it seemed
      return (this.even = at);
    }
    this.odd = Math.max(0, this.odd - 0.3);
    seen.push(at);
    if (seen.length > Beat.SPAN) seen.shift();
    this.gap = Beat.line(seen);
    const expected = this.even + Math.max(1, Math.round((at - this.even) / this.gap)) * this.gap;
    this.even = seen.length < 8 || Math.abs(at - expected) > this.gap ? at : expected + Beat.LEAN * (at - expected);
    return this.even;
  }

  // The slope of the straight line through the frames, of which some may be lost
  private static line(at: number[]): number {
    const FEW = Math.min(5, at.length - 1);
    const spans = at.slice(FEW).map((t, i) => (t - at[i]) / FEW);
    const usual = spans.sort((x, y) => x - y)[spans.length >> 1];
    let place = at[0]; // of the frame before, on a grid that leans towards what was seen: at 50 per second single gaps are 17 or 33 ms
    const ns = [0];
    for (let i = 1; i < at.length; ++i) {
      let further = Math.round((at[i] - place) / usual);
      place += further * usual;
      place += 0.2 * (at[i] - place);
      if (!further && i > 1 && ns[i - 1] - ns[i - 2] > 1) --ns[i - 1]; // that one was late, and none was lost before it
      ns.push(ns[i - 1] + Math.max(1, further));
    }
    const mean = (all: number[]) => all.reduce((x, y) => x + y, 0) / all.length;
    const [mn, mt] = [mean(ns), mean(at)];
    return ns.reduce((x, k, i) => x + (k - mn) * (at[i] - mt), 0) / ns.reduce((x, k) => x + (k - mn) ** 2, 0);
  }
}

export interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}
export interface Luma {
  data: Uint8Array<ArrayBuffer>;
  at: number; // of the first value
  stride: number;
  width: number;
  height: number;
}

const GRID = 8; // pixels between two that are compared
const SEEN = 3; // values by which a pixel has to change

// The film around something that moves in it, to the pixel. Around a film a page has one colour, or the black bars of the player, while hardly any line through a film has. So
// every side goes outwards until it meets such lines, or inwards as long as it lies on them. In a quiet scene only a part of the film moves
export function around(start: Box, { data, at, stride, width, height }: Luma): Box | undefined {
  let [left, top, right, bottom] = [start.x, start.y, start.x + start.width, start.y + start.height];
  const flat = (upright: boolean, line: number): boolean => {
    if (line < 0 || line >= (upright ? width : height)) return true;
    const [from, to] = upright ? [top, bottom] : [left, right];
    const step = Math.max(1, (to - from) >> 7);
    const values: number[] = [];
    for (let i = from + 2; i < to - 2; i += step) values.push(data[at + (upright ? i * stride + line : line * stride + i)]);
    const middle = [...values].sort((a, b) => a - b)[values.length >> 1];
    // Comments fly over the black bars too: these have exactly one value where there are none, a film never has
    return values.filter((v) => Math.abs(v - middle) <= 4).length > 0.97 * values.length || values.filter((v) => v === middle).length > 0.6 * values.length;
  };
  const plain = (upright: boolean, line: number, out: 1 | -1) => flat(upright, line) && flat(upright, line + 2 * out);
  for (let round = 0; round < 4; ++round) {
    const old = `${left} ${top} ${right} ${bottom}`;
    while (right - left > 64 && plain(true, left, -1)) ++left;
    while (left > 0 && !plain(true, left - 1, -1)) --left;
    while (right - left > 64 && plain(true, right - 1, 1)) --right;
    while (right < width && !plain(true, right, 1)) ++right;
    while (bottom - top > 64 && plain(false, top, -1)) ++top;
    while (top > 0 && !plain(false, top - 1, -1)) --top;
    while (bottom - top > 64 && plain(false, bottom - 1, 1)) --bottom;
    while (bottom < height && !plain(false, bottom, 1)) ++bottom;
    if (old === `${left} ${top} ${right} ${bottom}`) break;
  }
  return right - left > 200 && bottom - top > 110 ? { x: left, y: top, width: right - left, height: bottom - top } : undefined;
}

// What moves in a tab. Every picture is compared with the one before it, at points that lie GRID apart; the film is the largest region in which much changes again and again
export class Moving {
  private before?: Uint8Array;
  private columns = 0;
  private rows = 0;
  private counts = new Uint16Array(0);
  private pictures = 0;

  // Compares, and returns the share of the points that changed in `box` and around it
  take(luma: Luma, box?: Box): { inside: number; outside: number } {
    const [columns, rows] = [Math.floor(luma.width / GRID), Math.floor(luma.height / GRID)];
    const now = new Uint8Array(columns * rows);
    for (let r = 0, i = 0; r < rows; ++r)
      for (let c = 0, at = luma.at + luma.stride * (r * GRID + GRID / 2) + GRID / 2; c < columns; ++c, at += GRID) now[i++] = luma.data[at];
    const { before } = this;
    this.before = now;
    if (!before || columns !== this.columns || rows !== this.rows) {
      [this.columns, this.rows] = [columns, rows];
      this.forget();
      return { inside: 1, outside: 1 };
    }
    const inside = box ?? { x: 0, y: 0, width: luma.width, height: luma.height };
    const [left, right, top, bottom] = [inside.x, inside.x + inside.width, inside.y, inside.y + inside.height].map((v) => v / GRID - 0.5);
    const [changed, points] = [
      [0, 0],
      [0, 0],
    ]; // around it, inside
    let any = false;
    for (let r = 0, i = 0; r < rows; ++r)
      for (let c = 0; c < columns; ++c, ++i) {
        const moved = Math.abs(now[i] - before[i]) >= SEEN;
        if (moved) {
          ++this.counts[i];
          any = true;
        }
        const where = c >= left && c < right && r >= top && r < bottom ? 1 : 0;
        ++points[where];
        if (moved) ++changed[where];
      }
    if (any) ++this.pictures;
    return { inside: changed[1] / Math.max(1, points[1]), outside: changed[0] / Math.max(1, points[0]) };
  }

  forget(): void {
    this.counts = new Uint16Array(this.columns * this.rows);
    this.pictures = 0;
  }
  get seen(): number {
    return this.pictures;
  }

  // The film in what was compared since `forget`, to GRID pixels
  find(): Box | undefined {
    const { columns, rows, counts } = this;
    const least = Math.max(2, 0.12 * this.pictures);
    const on = counts.map((n) => (n >= least ? 1 : 0));
    // Regions of points that move with at most one still point between them
    const label = new Int32Array(on.length);
    let best: { points: number; xs: Uint32Array; ys: Uint32Array } | undefined;
    const stack: number[] = [];
    for (let i = 0, next = 0; i < on.length; ++i) {
      if (!on[i] || label[i]) continue;
      label[i] = ++next;
      stack.push(i);
      const [xs, ys] = [new Uint32Array(columns), new Uint32Array(rows)];
      let points = 0;
      while (stack.length) {
        const j = stack.pop()!;
        const [c, r] = [j % columns, Math.floor(j / columns)];
        ++points;
        ++xs[c];
        ++ys[r];
        for (let y = Math.max(0, r - 2); y <= Math.min(rows - 1, r + 2); ++y)
          for (let x = Math.max(0, c - 2); x <= Math.min(columns - 1, c + 2); ++x) {
            const k = y * columns + x;
            if (on[k] && !label[k]) {
              label[k] = next;
              stack.push(k);
            }
          }
      }
      if (points > (best?.points ?? 0)) best = { points, xs, ys };
    }
    if (!best || best.points < 40) return undefined;
    // Rows and columns in which hardly anything moves are something else that touches the film
    const range = (sums: Uint32Array) => {
      const moving = sums.filter((s) => s > 0).sort();
      const enough = 0.2 * moving[Math.floor(0.75 * moving.length)];
      return [sums.findIndex((s) => s > enough), sums.findLastIndex((s) => s > enough) + 1];
    };
    const [left, right] = range(best.xs);
    const [top, bottom] = range(best.ys);
    return { x: left * GRID, y: top * GRID, width: (right - left) * GRID, height: (bottom - top) * GRID };
  }
}
