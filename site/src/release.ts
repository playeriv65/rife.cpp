// What the page announces, read when it is built: nothing of it is typed into the page.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createMarkdownProcessor } from '@astrojs/markdown-remark';
import catalog from '../../models/models.json';
import android from '../../docs/android.md?raw';
import notes from '../../docs/kit_release_notes.md?raw';
import vulkan from '../../docs/vulkan.md?raw';

export type Language = 'zh' | 'en';
export interface File {
  name: string;
  address: string;
  bytes: number;
  sha256: string;
}

// The folder `files` of the site: kit-v<version> with the packages of RIFE Kit, once there is a release of it, and models-<date>
const folder = resolve(process.env['RIFE_FILES'] ?? 'RIFE_FILES is not set');
const newest = readdirSync(folder)
  .filter((name) => /^kit-v\d/.test(name))
  .sort((a, b) => a.localeCompare(b, 'en', { numeric: true }))
  .at(-1);

function packagesOf(release: string) {
  const files: File[] = readdirSync(join(folder, release)).map((name) => {
    const data = readFileSync(join(folder, release, name));
    return { name, address: `/files/${release}/${name}`, bytes: data.length, sha256: createHash('sha256').update(data).digest('hex') };
  });
  const ending = (end: string) => files.find(({ name }) => name.startsWith('RIFE-Kit-') && name.endsWith(end));
  const [setup, portable] = [ending('-setup.exe'), ending('-portable.zip')];
  if (!setup || !portable) throw new Error(`the packages for Windows are missing in ${join(folder, release)}`);
  return {
    version: release.slice('kit-v'.length),
    programs: { setup, portable, linux: ending('-linux-x64.tar.gz'), android: ending('.apk') },
    sources: files.filter(({ name }) => name.includes('-mpv-sources')),
  };
}
export const packages = newest && packagesOf(newest);

export const models = catalog.models.map(({ url, size, sha256, ...about }) => {
  const [tag, name] = url.split('/').slice(-2) as [string, string];
  return { ...about, file: { name, address: `/files/${tag}/${name}`, bytes: size, sha256 } };
});

// The section of docs/kit_release_notes.md, whose first half is English
const HEADINGS = { en: '## What changed\n', zh: '## 变化\n' };
export async function changes(language: Language): Promise<string> {
  const text = notes.split(HEADINGS[language])[1]?.split(/^(?:## |---$)/m)[0];
  if (!text) throw new Error(`docs/kit_release_notes.md has no "${HEADINGS[language].trim()}"`);
  return (await (await createMarkdownProcessor()).render(text)).code;
}

// Every time on the page is that of ONE new frame, end to end, in ms, mean: docs/vulkan.md says what that is, and all of them have the same kind of frames
const found = (text: string, what: RegExp, where: string) => {
  const all = what.exec(text)?.slice(1);
  if (!all) throw new Error(`${where} has no ${what}`);
  return all as [string, ...string[]];
};
const section = (heading: string) => found(vulkan, new RegExp(`## (${heading}[^\\n]*\\n[\\s\\S]*?)\\n## `), 'docs/vulkan.md')[0];
const time = (text: string, what: RegExp) => Number(found(text, what, 'docs/vulkan.md')[0]);

const own = section('One new frame, end to end');
export const method = own
  .split('\n')[0]!
  .toLowerCase()
  .replace(/[^\w -]/g, '')
  .replaceAll(' ', '-');
const on = (device: string, level: string) => time(own, new RegExp(`^\\| ${device} \\| \`${level}\` \\| ([\\d.]+) \\|`, 'm'));

// A film in 4K on a GPU in a processor, 720 lines, block 3, and what a phone takes in a player that fills in 1080p
export const laptop4K = found(own, /4K on the Radeon 780M, `720\/3`, 4:4:4: ([\d.]+) ms/, 'docs/vulkan.md')[0];
export const phoneWatts = found(android, /\| 1080p \(1920 x 800\) \| 700 MHz \|[^|]*\|[^|]*\| ([\d.]+) \|/, 'docs/android.md')[0];

// Other programs and rife.cpp on one graphics card
const [original, bundled] = section('Beside other engines on one card').split('**the bundled model') as [string, string];
const row = (name: string) => new RegExp(`^\\| ${name}[^|]*\\|[^|]*\\|[^|]*\\| ([\\d.]+) \\|`, 'm');
export const compared = {
  others: ['ncnn', 'PyTorch', 'ONNX Runtime', 'TensorRT'].map((name) => ({ name, ms: time(original, row(name)) })),
  same: time(original, row('rife.cpp')),
  quality: time(bundled, row('rife.cpp, Vulkan, `720/4`')),
  balanced: time(bundled, row('rife.cpp, Vulkan, `720/3`')),
};

// The three presets as they are where nobody has timed the GPU (docs/levels.md)
export const presets = (
  [
    [360, 3],
    [720, 3],
    [720, 4],
  ] as const
).map(([lines, block]) => ({ lines, block, ms: on('Radeon 780M', `${lines}/${block}`) }));

// The second of them on three devices
export const speeds = ['Quadro RTX 6000', 'Radeon 780M', 'Snapdragon 8 Elite Gen 5'].map((device) => ({ device, ms: on(device, '720/3') }));
if (speeds[0]!.ms !== compared.balanced) throw new Error('docs/vulkan.md has two times of the Quadro RTX 6000 for 720/3');

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
