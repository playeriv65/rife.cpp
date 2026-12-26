// What a phone cannot show a debugger: with ?log in the address RIFE Kit writes down over the page what the browser and its GPU are, what is allocated, which work takes
// long, and what fails. The person at the phone copies or shares it; nothing is sent by itself. Loaded before the engine (app/web/flutter_bootstrap.js), it wraps the
// functions of WebGPU, so the engine knows nothing of it.
export {};
const BIG = 1 << 20; // bytes of an allocation with a line of its own
const LONG = 100; // ms of a submit with one
const KEPT = 'rife-kit.log'; // in the storage of the tab, which outlives a page that the browser throws away and loads again

const chinese = navigator.language.startsWith('zh');
const mb = (bytes: number) => `${(bytes / BIG).toFixed(1)} MB`;

const lines: (() => string)[] = [];
const box = document.createElement('pre');
let due = false;
function text(): string {
  return [...head, ...lines.map((line) => line()), '', ...[...devices].flatMap(living)].join('\n');
}
function write(line: string | (() => string)): void {
  const at = (performance.now() / 1000).toFixed(2).padStart(7);
  lines.push(() => `${at}  ${typeof line === 'string' ? line : line()}`);
  if (due) return;
  due = true;
  setTimeout(() => {
    due = false;
    const end = box.scrollHeight - box.scrollTop - box.clientHeight < 40;
    box.textContent = text();
    if (end) box.scrollTop = box.scrollHeight;
    try {
      sessionStorage.setItem(KEPT, box.textContent.slice(-400_000));
    } catch {
      // Too long for it
    }
  }, 300);
}

const head = [
  `RIFE Kit ${new URL(document.baseURI).pathname}  ${new Date().toISOString()}`,
  navigator.userAgent,
  `screen ${screen.width}x${screen.height} x${devicePixelRatio}, page ${innerWidth}x${innerHeight}, ${navigator.hardwareConcurrency} threads, ${navigator.maxTouchPoints} fingers, ${navigator.language}, WebGPU ${!!navigator.gpu}`,
];

// What a device holds
interface Held {
  object: GPUBuffer | GPUTexture;
  bytes: number;
  what: string;
}
class Watched {
  readonly held = new Map<GPUBuffer | GPUTexture, Held>();
  sum = 0;
  most = 0;
  submits = 0;
  longest = 0;
  done = 0; // when the GPU finished the last one
  constructor(readonly number: number) {}

  add(object: GPUBuffer | GPUTexture, bytes: number, what: string): void {
    this.held.set(object, { object, bytes, what });
    this.sum += bytes;
    this.most = Math.max(this.most, this.sum);
    const { sum } = this;
    if (bytes >= BIG) write(() => `+ ${mb(bytes)}  ${what}  "${object.label}"  sum ${mb(sum)}  (GPU ${this.number})`);
  }
  remove(object: GPUBuffer | GPUTexture): void {
    this.sum -= this.held.get(object)?.bytes ?? 0;
    this.held.delete(object);
  }
}
const devices = new Set<Watched>();
let made = 0;

function living(of: Watched): string[] {
  const all = new Map<string, { bytes: number; count: number }>();
  for (const { object, bytes, what } of of.held.values()) {
    const name = `${object.label || '-'}  ${what}`;
    const { bytes: b, count } = all.get(name) ?? { bytes: 0, count: 0 };
    all.set(name, { bytes: b + bytes, count: count + 1 });
  }
  const big = [...all].filter(([, { bytes }]) => bytes >= BIG).sort(([, a], [, b]) => b.bytes - a.bytes);
  return [
    `GPU ${of.number} holds ${mb(of.sum)} in ${of.held.size}, at most ${mb(of.most)}; ${of.submits} submits, the longest ${Math.round(of.longest)} ms`,
    ...big.map(([name, { bytes, count }]) => `  ${mb(bytes)}  ${count} x ${name}`),
  ];
}

const VALUES: Record<string, number> = { r: 1, rg: 2, rgba: 4, bgra: 4 };
function bytesOf({ width, height, depthOrArrayLayers, format }: GPUTexture): number {
  const [, values, bits] = /^(rgba|bgra|rg|r)(\d+)/.exec(format) ?? [, 'rgba', '8'];
  return (width * height * depthOrArrayLayers * VALUES[values] * Number(bits)) / 8;
}

function watch(device: GPUDevice): void {
  const of = new Watched(++made);
  devices.add(of);
  const { queue } = device;
  const [buffer, texture, submit, destroy] = [device.createBuffer, device.createTexture, queue.submit, device.destroy].map((f, i) =>
    (f as (...all: unknown[]) => unknown).bind(i === 2 ? queue : device),
  );
  const kept = <T extends GPUBuffer | GPUTexture>(object: T, bytes: number, what: string): T => {
    of.add(object, bytes, what);
    const end = object.destroy.bind(object);
    object.destroy = () => (of.remove(object), end());
    return object;
  };
  device.createBuffer = (d) => kept(buffer(d) as GPUBuffer, d.size, 'buffer');
  device.createTexture = (d) => {
    const made = texture(d) as GPUTexture;
    return kept(made, bytesOf(made), `${made.width}x${made.height} ${made.format}`);
  };
  queue.submit = (commands) => {
    const start = performance.now();
    submit(commands);
    ++of.submits;
    void queue.onSubmittedWorkDone().then(() => {
      const now = performance.now();
      const took = now - Math.max(start, of.done); // those before it are not its time
      of.done = now;
      of.longest = Math.max(of.longest, took);
      if (took > LONG) write(`a submit of ${Math.round(took)} ms (GPU ${of.number})`);
    });
  };
  const gone = (why: string) => {
    write(`GPU ${of.number} ${why}; it held ${mb(of.sum)}, at most ${mb(of.most)}; ${of.submits} submits, the longest ${Math.round(of.longest)} ms`);
    of.held.clear();
    devices.delete(of);
  };
  device.destroy = () => {
    if (devices.has(of)) gone('was given back');
    destroy();
  };
  device.addEventListener('uncapturederror', ({ error }) => write(`${error.constructor.name} (GPU ${of.number}): ${error.message}`));
  void device.lost.then(({ reason, message }) => devices.has(of) && gone(`IS LOST: ${reason ?? 'no reason'}, "${message}"`));
}

let told = false;
if (navigator.gpu) {
  const { requestAdapter } = GPU.prototype;
  GPU.prototype.requestAdapter = async function (options) {
    const adapter = await requestAdapter.call(this, options);
    if (!adapter) write('there is no adapter');
    else if (!told) {
      told = true;
      const { vendor, architecture, device, description } = adapter.info;
      write(`GPU: ${[vendor, architecture, device, description].filter(Boolean).join(' / ')}`);
      write(`features: ${[...adapter.features].sort().join(' ')}`);
      const limits: string[] = [];
      for (const name in adapter.limits) {
        const value = (adapter.limits as unknown as Record<string, unknown>)[name];
        if (typeof value === 'number') limits.push(`${name} ${value}`);
      }
      write(`limits: ${limits.join(', ')}`);
    }
    return adapter;
  };
  const { requestDevice } = GPUAdapter.prototype;
  GPUAdapter.prototype.requestDevice = async function (descriptor) {
    try {
      const device = await requestDevice.call(this, descriptor);
      watch(device);
      write(`GPU ${made} opened with ${[...device.features].sort().join(' ')}`);
      return device;
    } catch (e) {
      write(`no device: ${e}`);
      throw e;
    }
  };
}

const said = (all: unknown[]) => all.map((e) => (e instanceof Error ? `${e.name}: ${e.message}\n${e.stack ?? ''}` : String(e))).join(' ');
for (const kind of ['warn', 'error'] as const) {
  const before = console[kind].bind(console);
  console[kind] = (...all) => (write(`${kind}: ${said(all)}`), before(...all));
}
addEventListener('error', (e) => write(`error: ${said([e.error ?? e.message])}`));
addEventListener('unhandledrejection', (e) => write(`error in a promise: ${said([e.reason])}`));
document.addEventListener('visibilitychange', () => write(`the page is ${document.visibilityState}`));
for (const event of ['loadedmetadata', 'playing', 'pause', 'waiting', 'error'])
  document.addEventListener(
    event,
    ({ target: v }) => {
      if (!(v instanceof HTMLVideoElement)) return;
      const canvas = v.parentElement?.querySelector('canvas');
      write(
        `film ${event}: ${v.videoWidth}x${v.videoHeight} at ${v.currentTime.toFixed(2)} s ${v.error?.message ?? ''}, canvas ${canvas?.width}x${canvas?.height}`,
      );
    },
    true, // these do not rise
  );
const probe = document.createElement('video');
write(
  `plays: ${Object.entries({ h264: 'avc1.640028', hevc: 'hvc1.1.6.L120.90', av1: 'av01.0.08M.08' })
    .map(([name, codec]) => `${name} ${probe.canPlayType(`video/mp4; codecs="${codec}"`) || 'no'}`)
    .join(', ')}; full screen ${document.fullscreenEnabled ?? 'no'}`,
);
const frames: number[] = [];
requestAnimationFrame(function frame(now) {
  if (frames.push(now) < 61) requestAnimationFrame(frame);
  else write(`the browser draws ${(60_000 / (now - frames[0])).toFixed(0)} pictures per second`);
});

// The page before this one in the tab, if the browser has thrown it away
const before = sessionStorage.getItem(KEPT);
sessionStorage.removeItem(KEPT);
if (before) head.unshift(before, '', '======== the page was loaded again ========');
addEventListener('pagehide', () => sessionStorage.removeItem(KEPT)); // not called when a page crashes

const panel = document.createElement('div');
panel.id = 'log';
const PLACE = 'position:fixed;left:0;z-index:1000;flex-direction:column;display:flex;background:#000d;color:#ddd;touch-action:pan-y;';
box.style.cssText =
  'margin:0;padding:4px 8px;overflow:auto;flex:1;font:11px/1.35 ui-monospace,monospace;white-space:pre-wrap;overflow-wrap:anywhere;user-select:text;-webkit-user-select:text';
const bar = document.createElement('div');
bar.style.cssText = 'display:flex;gap:8px;padding:6px 8px';
const button = (name: string, act: (own: HTMLButtonElement) => unknown) => {
  const own = document.createElement('button');
  own.textContent = name;
  own.style.cssText = 'font:600 15px system-ui,sans-serif;padding:8px 14px;border:0;border-radius:8px;background:#2b74f0;color:#fff';
  own.onclick = () => act(own);
  bar.append(own);
  return own;
};
const copy = button(chinese ? '复制' : 'Copy', async () => {
  const name = copy.textContent;
  await navigator.clipboard.writeText(text());
  copy.textContent = chinese ? '已复制' : 'Copied';
  setTimeout(() => (copy.textContent = name), 1500);
});
const share = button(chinese ? '分享' : 'Share', async () => {
  const file = new File([text()], 'rife-kit-log.txt', { type: 'text/plain' });
  const what = navigator.canShare?.({ files: [file] }) ? { files: [file] } : { text: text() };
  await navigator.share(what).catch((e: Error) => e.name !== 'AbortError' && write(`not shared: ${e}`));
});
// Folded it is one small button at the left edge, where RIFE Kit has nothing to press
let open = true;
const fold = button('', () => show(!open));
function show(on: boolean): void {
  open = on;
  panel.style.cssText = `${PLACE}${on ? 'right:0;top:0;max-height:45%;padding-top:env(safe-area-inset-top)' : 'top:42%;opacity:.7;border-radius:0 10px 10px 0'}`;
  box.style.display = copy.style.display = on ? '' : 'none';
  share.style.display = on && 'share' in navigator ? '' : 'none';
  fold.textContent = on ? (chinese ? '收起' : 'Fold') : chinese ? '日志' : 'Log';
}
show(true);
panel.append(bar, box);
document.body.append(panel);
