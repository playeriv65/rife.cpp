// How a file gets another frame rate: src/core/new_rate.h in WebAssembly, the same for the program `rife`.
import { start, text, type Exports } from './plan.js';

export interface Fraction {
  num: number;
  den: number;
}
export const value = ({ num, den }: Fraction): number => num / den;

export interface Source {
  fps: Fraction; // the mean
  grid: Fraction; // the times are multiples of 1 / grid, unless the frames last arbitrarily long
  tick: number; // s to which the file rounds its times
}
export const enum Shown {
  First,
  New,
  Second,
}

export class NewRate {
  private constructor(private readonly wasm: Exports) {}
  static async open(plan: WebAssembly.Module): Promise<NewRate> {
    return new NewRate(await start(plan));
  }

  // `60`, `23.976`, `24000/1001`, or `2x` of the video's own rate; `changes`: whether the video gets other frames by it
  rate(written: string, { fps: own, grid }: Pick<Source, 'fps' | 'grid'>): { rate: Fraction; changes: boolean } {
    return this.with(this.chars(written), (at) =>
      this.fractions([own, grid, own], (from) => {
        const what = this.wasm.rife_web_rate(at, from, from + 16, from + 32);
        if (what === 1) throw new Error(text(this.wasm.memory, this.wasm.rife_web_error()));
        const [num, den] = new BigInt64Array(this.wasm.memory.buffer, from + 32, 2);
        return { rate: { num: Number(num), den: Number(den) }, changes: what === 0 };
      }),
    );
  }

  // One file at a time. Output frames are asked for in order: while `wants(n)`, `add` the time of the next source frame or `end`; then `at(n)`
  begin({ fps, grid, tick }: Source, rate: Fraction, slowdown: number): void {
    this.fractions([fps, grid, rate], (at) => this.wasm.rife_web_file(at, at + 16, tick, at + 32, slowdown));
  }
  // How many frames come out of a source of so many seconds, before it is read
  expected(seconds: number): number {
    return this.wasm.rife_web_file_expected(seconds);
  }
  wants(n: number): boolean {
    return !!this.wasm.rife_web_file_wants(n);
  }
  add(time: number): void {
    this.wasm.rife_web_file_add(time);
  }
  end(): void {
    this.wasm.rife_web_file_end();
  }
  // How far output frame n is on the way between the last two source frames, 0 to 1; nothing behind the end
  at(n: number): number | undefined {
    const t = this.wasm.rife_web_file_at(n);
    return Number.isNaN(t) ? undefined : t;
  }
  // What is shown at this `at`, if the picture moves from one to the other: else the first instead of a new one
  shown(t: number): Shown {
    return this.wasm.rife_web_file_shown(t);
  }
  // How many new frames lie between the last two source frames: 0 if output frame n is none, 1 if it is the only one, 2 for more
  beside(n: number): number {
    return this.wasm.rife_web_file_beside(n);
  }

  private chars(written: string): Uint8Array {
    return new TextEncoder().encode(`${written}\0`);
  }
  private with<T>(bytes: Uint8Array, use: (at: number) => T): T {
    const at = this.wasm.rife_web_memory(bytes.length);
    new Uint8Array(this.wasm.memory.buffer, at, bytes.length).set(bytes);
    try {
      return use(at);
    } finally {
      this.wasm.rife_web_release(at);
    }
  }
  private fractions<T>(all: Fraction[], use: (at: number) => T): T {
    return this.with(new Uint8Array(new BigInt64Array(all.flatMap(({ num, den }) => [BigInt(num), BigInt(den)])).buffer), use);
  }
}
