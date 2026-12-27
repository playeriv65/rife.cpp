// Times the same work again and again, as every speed test of ours does: src/core/warm_up.h in plan.wasm says from when on the times count and when there are enough
import type { Exports } from './plan.js';

const AHEAD = 6; // on their way: with few the GPU waits for the browser and lowers its clock
const TICK = 0.1; // ms: browsers round to it

export class SpeedTest {
  // first: nothing has kept the GPU busy before. brief: a few times are enough
  constructor(
    private readonly wasm: Pick<Exports, 'rife_web_warm_up' | 'rife_web_warm_up_begin' | 'rife_web_warm_up_add' | 'rife_web_warm_up_settled'>,
    first: boolean,
    brief = false,
  ) {
    wasm.rife_web_warm_up(Number(first), TICK, Number(brief));
  }

  // ms of the work, which says itself how long the GPU took, or 0 where the browser does not tell. span: ms that count at least
  async times(work: () => Promise<number>, span: number, signal?: AbortSignal): Promise<number[]> {
    const [WARM, , ENOUGH] = [0, 1, 2];
    const all: number[] = [];
    const waiting: Promise<void>[] = [];
    let step = WARM;
    const one = async () => {
      const start = performance.now();
      const gpu = await work();
      if (step === ENOUGH) return;
      const now = performance.now();
      const ms = gpu || (now - start) / AHEAD;
      step = this.wasm.rife_web_warm_up_add(ms, now);
      if (step !== WARM) all.push(ms);
    };
    this.wasm.rife_web_warm_up_begin(performance.now(), span);
    while (step !== ENOUGH) {
      signal?.throwIfAborted();
      waiting.push(one());
      if (waiting.length >= AHEAD) await waiting.shift();
    }
    await Promise.all(waiting);
    return all;
  }
  // Whether the times stayed the same before they counted: else other programs use the GPU
  get settled(): boolean {
    return !!this.wasm.rife_web_warm_up_settled();
  }
}
