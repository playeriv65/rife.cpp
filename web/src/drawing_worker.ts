// drawing.ts in a worker: calls of its methods come as messages, and what it tells the page goes back as such. The other side is Remote in player.ts
import { begin, type Arrived, type Drawing, type Given, type Status, type Times } from './drawing.js';
import type { Kept } from './choice.js';

// Times of the page are in ms since 1970: the two have different clocks
export type Asked =
  | { do: 'begin'; given: Given; canvas: OffscreenCanvas }
  | { do: 'known'; times?: Times }
  | { do: 'arrived'; frame: Arrived; source?: VideoFrame }
  | { do: 'cut'; cut: number }
  | { do: 'sound'; hold: number; audible: boolean }
  | { do: 'on'; on: boolean }
  | { do: 'wanted'; name: string }
  | { do: 'choose'; kept: Kept }
  | { do: 'stop' };
export type Told =
  | { able: boolean } // whether a worker can draw here at all
  | { kernels: [done: number, needed: number] }
  | { asks: string } // for `known`
  | { keep: string; times: Times }
  | { begun: true }
  | { seen: boolean; cut: number }
  | { wants: boolean }
  | { behind: number }
  | { status: Status }
  | { warns: string } // for the console of the page, which a report has
  | { failed: { message: string; name: string; cause?: unknown } };

const STATUS = 250; // ms
const tell = (told: Told) => postMessage(told);
const failed = (e: unknown) => {
  const { message = `${e}`, name = 'Error', cause } = (e ?? {}) as Error;
  tell({ failed: { message, name, cause } });
};
console.warn = (...all: unknown[]) => tell({ warns: all.map((e) => (e instanceof Error ? `${e.name}: ${e.message}` : String(e))).join(' ') });
let drawing: Drawing | undefined;
let known: ((times?: Times) => void) | undefined;

async function start(given: Given, canvas: OffscreenCanvas): Promise<void> {
  drawing = await begin(
    given,
    canvas,
    {
      seen: (seen, cut) => tell({ seen, cut }),
      wants: (wants) => tell({ wants }),
      behind: (behind) => tell({ behind }),
      failed,
    },
    {
      get: (asks) => new Promise((done) => ((known = done), tell({ asks }))),
      keep: (keep, times) => tell({ keep, times }),
    },
    (...kernels) => tell({ kernels }),
  );
  const status = () => drawing!.stopped || tell({ status: drawing!.status() });
  status();
  setInterval(status, STATUS);
  tell({ begun: true });
}

onmessage = ({ data }: MessageEvent<Asked>) => {
  try {
    if (data.do === 'begin') void start(data.given, data.canvas).catch(failed);
    if (data.do === 'known') known?.(data.times);
    if (data.do === 'arrived') {
      const { frame, source } = data;
      try {
        drawing?.arrived({ ...frame, now: frame.now - performance.timeOrigin }, source);
      } finally {
        source?.close(); // one of the few pictures of the decoder
      }
    }
    if (data.do === 'cut') drawing?.cutAt(data.cut);
    if (data.do === 'sound') drawing?.sound(data.hold, data.audible);
    if (data.do === 'on' && drawing) drawing.on = data.on;
    if (data.do === 'wanted' && drawing) drawing.wanted = data.name;
    if (data.do === 'choose') drawing?.choose(data.kept);
    if (data.do === 'stop') {
      drawing?.stop();
      close();
    }
  } catch (e) {
    failed(e);
  }
};
void (async () => tell({ able: typeof requestAnimationFrame === 'function' && !!(await navigator.gpu?.requestAdapter()) }))();
