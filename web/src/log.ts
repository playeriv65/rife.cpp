// The one log of RIFE Kit in a browser: what the browser and its GPU are, what is allocated, which work takes long, what fails, and what the app itself writes (add,
// app/lib/src/web/web_log.dart). A person sends it as a report, or with ?log in the address sees it over the page, for phones without a debugger; nothing is sent by
// itself. Loaded before the engine (app/web/flutter_bootstrap.js), it wraps the functions of WebGPU, so the engine knows nothing of it.
const BIG = 1 << 20; // bytes of an allocation with a line of its own
const LONG = 100; // ms of a submit with one
const KEPT = 'rife-kit-log'; // in the storage of the site, where it outlives a page that the browser throws away
const MOST = 200_000; // letters; the oldest go first
const ALIKE = 100; // lines that differ in numbers only

const chinese = navigator.language.startsWith('zh');
const mb = (bytes: number) => `${(bytes / BIG).toFixed(1)} MB`;
const stored = () => {
  try {
    return localStorage.getItem(KEPT) ?? '';
  } catch {
    return ''; // not allowed
  }
};

const facts: string[] = []; // of the browser and its GPU: they never have to make room
let lines = stored();
let clean = (text: string) => text;
const written = new Map<string, number>();
const box = document.createElement('pre');
let due = false;

function store(): void {
  try {
    localStorage.setItem(KEPT, lines);
  } catch {
    // Full, or not allowed: it is there until the page is closed
  }
}
function show(): void {
  if (!shown) return;
  const end = box.scrollHeight - box.scrollTop - box.clientHeight < 40;
  box.textContent = read().replace(/^\d{4}-\d\d-\d\d /gm, '');
  if (end) box.scrollTop = box.scrollHeight;
}
/** Whole lines, which are stored before this returns: what comes next may be the crash that they explain. */
export function add(text: string): void {
  append(text);
  store();
}
function append(text: string): void {
  lines += text;
  if (lines.length > MOST) lines = lines.slice(lines.indexOf('\n', lines.length - MOST / 2) + 1);
  if (due) return;
  due = true;
  setTimeout(() => {
    due = false;
    store();
    show();
  }, 300);
}
/** All of it: the facts, the lines, the oldest first, and what the GPU holds now. */
export function read(): string {
  return [...facts, '', lines.trimEnd(), ...[...devices].flatMap(living), ''].join('\n');
}
/** What takes names out of every line from now on. Before that no film is open. */
export function cleanWith(cleaner: (text: string) => string): void {
  clean = cleaner;
}

function write(line: string): void {
  const kind = line.replace(/\d+/g, '0');
  const times = (written.get(kind) ?? 0) + 1;
  written.set(kind, times);
  if (times > ALIKE) return;
  // Of the addresses of our own files only the file
  const text = clean(line.replaceAll(document.baseURI, '')).trimEnd().replaceAll('\n', '\n  ');
  append(`${new Date().toISOString().replace('T', ' ')} page: ${text}${times === ALIKE ? ' (no more lines like this one)' : ''}\n`);
}

/** The system: what the browser calls itself, and where that hides the device and its version, those. */
export async function system(): Promise<string> {
  interface Hints {
    getHighEntropyValues(names: string[]): Promise<{ model?: string; platform?: string; platformVersion?: string }>;
  }
  const hints = (navigator as { userAgentData?: Hints }).userAgentData;
  const { model, platform, platformVersion } = (await hints?.getHighEntropyValues(['model', 'platformVersion']).catch(() => undefined)) ?? {};
  const more = [model, [platform, platformVersion].filter(Boolean).join(' ')].filter(Boolean).join(', ');
  return navigator.userAgent + (more && ` [${more}]`);
}

facts.push(
  `RIFE Kit ${document.baseURI.split('/').at(-2)}`,
  navigator.userAgent,
  `screen ${screen.width}x${screen.height} x${devicePixelRatio}, page ${innerWidth}x${innerHeight}, ${navigator.hardwareConcurrency} threads, ${navigator.maxTouchPoints} fingers, ${navigator.language}, WebGPU ${!!navigator.gpu}`,
);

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
    if (bytes >= BIG) write(`+ ${mb(bytes)}  ${what}  "${object.label}"  sum ${mb(sum)}  (GPU ${this.number})`);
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
      facts.push(`GPU: ${[vendor, architecture, device, description].filter(Boolean).join(' / ')}`);
      facts.push(`features: ${[...adapter.features].sort().join(' ')}`);
      const limits: string[] = [];
      for (const name in adapter.limits) {
        const value = (adapter.limits as unknown as Record<string, unknown>)[name];
        if (typeof value === 'number') limits.push(`${name} ${value}`);
      }
      facts.push(`limits: ${limits.join(', ')}`);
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
document.addEventListener('visibilitychange', () => {
  write(`the page is ${document.visibilityState}`);
  store(); // a phone may end it now
});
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
facts.push(
  `plays: ${Object.entries({ h264: 'avc1.640028', hevc: 'hvc1.1.6.L120.90', av1: 'av01.0.08M.08' })
    .map(([name, codec]) => `${name} ${probe.canPlayType(`video/mp4; codecs="${codec}"`) || 'no'}`)
    .join(', ')}; full screen ${document.fullscreenEnabled ?? 'no'}`,
);
const frames: number[] = [];
requestAnimationFrame(function frame(now) {
  if (frames.push(now) < 61) requestAnimationFrame(frame);
  else facts.push(`the browser draws ${(60_000 / (now - frames[0])).toFixed(0)} pictures per second`);
});

// The log over the page
let shown = false;
let ask: ((closed: () => void) => void) | undefined;
const panel = document.createElement('div');
panel.id = 'log';
const PLACE = 'position:fixed;left:0;z-index:1000;flex-direction:column;display:flex;background:#000d;color:#ddd;touch-action:pan-y;';
box.style.cssText =
  'margin:0;padding:4px 8px;overflow:auto;flex:1;font:11px/1.35 ui-monospace,monospace;white-space:pre-wrap;overflow-wrap:anywhere;user-select:text;-webkit-user-select:text';
const bar = document.createElement('div');
bar.style.cssText = 'display:flex;flex-wrap:wrap;gap:8px;padding:6px 8px';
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
  await navigator.clipboard.writeText(read());
  copy.textContent = chinese ? '已复制' : 'Copied';
  setTimeout(() => (copy.textContent = name), 1500);
});
const share = button(chinese ? '分享' : 'Share', async () => {
  const file = new File([read()], 'rife-kit-log.txt', { type: 'text/plain' });
  const what = navigator.canShare?.({ files: [file] }) ? { files: [file] } : { text: read() };
  await navigator.share(what).catch((e: Error) => e.name !== 'AbortError' && write(`not shared: ${e}`));
});
const send = button(chinese ? '发送报告' : 'Send report', () => {
  panel.style.display = 'none'; // the sheet needs the room
  ask?.(() => fold(false));
});
/** What opens the sheet that shows the report and sends it, and calls `closed` after it: the app is there, and it knows where to. */
export function onSend(open: (closed: () => void) => void): void {
  ask = open;
  fold(unfolded);
}
// The model and the plan are those of the page, from beside it
const why = button(chinese ? '为什么慢' : 'Why slow', async () => {
  why.disabled = true;
  try {
    const { causes } = await import('./causes.js');
    const files = new URL('../../files/', document.baseURI);
    const { models } = (await (await fetch(new URL('models.json', files))).json()) as { models: { tags: string[]; url: string }[] };
    const model = models.find(({ tags }) => tags.includes('recommended'))!.url.split('/releases/download/')[1];
    const [bytes, plan] = await Promise.all([
      fetch(new URL(model, files)).then((a) => a.arrayBuffer()),
      WebAssembly.compileStreaming(fetch(new URL('plan.wasm', import.meta.url))),
    ]);
    await causes(bytes, plan, write);
    write('done');
  } catch (e) {
    write(`error: ${said([e])}`);
  }
  why.disabled = false;
});
// Folded it is one small button at the left edge, where RIFE Kit has nothing to press
let unfolded = true;
const handle = button('', () => fold(!unfolded));
function fold(open: boolean): void {
  unfolded = open;
  panel.style.cssText = `${PLACE}${open ? 'right:0;top:0;max-height:45%;padding-top:env(safe-area-inset-top)' : 'top:42%;opacity:.7;border-radius:0 10px 10px 0'}`;
  box.style.display = copy.style.display = why.style.display = open ? '' : 'none';
  share.style.display = open && 'share' in navigator ? '' : 'none';
  send.style.display = open && ask ? '' : 'none';
  handle.textContent = open ? (chinese ? '收起' : 'Fold') : chinese ? '日志' : 'Log';
}
panel.append(bar, box);
if (new URLSearchParams(location.search).has('log')) {
  shown = true;
  fold(true);
  document.body.append(panel);
  show();
}
