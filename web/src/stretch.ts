// Sound that lasts longer with the same pitch, for slow motion: pieces of it are laid over each other later than they were, each one moved a little to where it goes on best
// from the one before (WSOLA, Verhelst and Hermans 1993).
const PIECE = 0.02; // s, by which one piece is later than the last one; every one is twice as long
const SEARCH = 0.01; // s to either side

export class Stretch {
  private readonly hop: number;
  private readonly reach: number;
  private readonly rise: Float32Array;
  private sound: Float32Array[]; // from sample `first` on
  private first = 0;
  private read = 0; // samples so far
  private written = 0;
  private pieces = 0;
  private last = 0; // where the last piece begins

  constructor(
    channels: number,
    rate: number,
    private readonly times: number,
  ) {
    this.hop = Math.round(PIECE * rate);
    this.reach = Math.round(SEARCH * rate);
    this.rise = Float32Array.from({ length: this.hop }, (_, i) => 0.5 - 0.5 * Math.cos((Math.PI * (i + 0.5)) / this.hop));
    this.sound = Array.from({ length: channels }, () => new Float32Array(0));
  }

  // The next samples of every channel; returns those that are done
  push(samples: Float32Array[]): Float32Array[] {
    this.append(samples);
    return this.made(Infinity);
  }
  end(): Float32Array[] {
    const length = Math.round(this.read * this.times);
    const silence = new Float32Array(3 * this.hop + 2 * this.reach);
    this.append(this.sound.map(() => silence));
    return this.made(length);
  }

  private append(samples: Float32Array[]): void {
    const keep = Math.max(0, Math.min(this.last, this.place(this.pieces) - this.reach) - this.first);
    this.sound = this.sound.map((old, c) => {
      const all = new Float32Array(old.length - keep + samples[c].length);
      all.set(old.subarray(keep));
      all.set(samples[c], old.length - keep);
      return all;
    });
    this.first += keep;
    this.read += samples[0].length;
  }
  // Its middle is at the time of what is heard then
  private place(piece: number): number {
    return Math.max(0, Math.round(((piece + 1) * this.hop) / this.times) - this.hop);
  }

  private made(length: number): Float32Array[] {
    const { hop, reach } = this;
    const parts: Float32Array[][] = this.sound.map(() => []);
    const end = this.first + this.sound[0].length;
    for (; this.written < length && Math.max(this.last, this.place(this.pieces) + reach) + 2 * hop <= end; ++this.pieces) {
      const at = this.pieces ? this.best(this.place(this.pieces)) : 0;
      const n = Math.min(hop, length - this.written);
      this.sound.forEach((s, c) => {
        const out = new Float32Array(n);
        const [before, now] = [this.last + hop - this.first, at - this.first];
        for (let i = 0; i < n; ++i) out[i] = this.pieces ? s[before + i] + this.rise[i] * (s[now + i] - s[before + i]) : s[now + i];
        parts[c].push(out);
      });
      this.last = at;
      this.written += n;
    }
    return parts.map((all) => {
      const joined = new Float32Array(all.reduce((n, p) => n + p.length, 0));
      let at = 0;
      for (const p of all) (joined.set(p, at), (at += p.length));
      return joined;
    });
  }

  // The beginning near `place` that is most like what followed the last piece
  private best(place: number): number {
    const goes = this.last + this.hop - this.first;
    const from = Math.max(place - this.reach, this.first);
    let [found, most] = [place, 0]; // in silence every place is as good
    for (let at = from; at <= place + this.reach; ++at) {
      let [like, power] = [0, 1e-9];
      for (const s of this.sound)
        for (let i = 0; i < this.hop; i += 2) {
          const x = s[at - this.first + i];
          like += x * s[goes + i];
          power += x * x;
        }
      like /= Math.sqrt(power);
      if (like > most + 1e-9) [found, most] = [at, like];
    }
    return found;
  }
}
