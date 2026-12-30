// What the page announces, read when it is built: nothing of it is typed into the page.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createMarkdownProcessor } from '@astrojs/markdown-remark';
import catalog from '../../models/models.json';
import numbers from '../../docs/numbers.md?raw';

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

// The section of the notes of RIFE Kit (docs/release_notes.md there), whose first half is English
const HEADINGS = { en: '## What changed\n', zh: '## 变化\n' };
export async function changes(language: Language): Promise<string> {
  const text = readFileSync(process.env['RIFE_KIT_NOTES'] ?? 'RIFE_KIT_NOTES is not set', 'utf8')
    .split(HEADINGS[language])[1]
    ?.split(/^(?:## |---$)/m)[0];
  if (!text) throw new Error(`the notes of RIFE Kit have no "${HEADINGS[language].trim()}"`);
  return (await (await createMarkdownProcessor()).render(text)).code;
}

// Every figure on the page is in docs/numbers.md; a time is that of ONE new frame, end to end, in ms, mean
const section = (heading: string) => {
  const text = numbers.split('\n## ').find((part) => part.startsWith(heading));
  if (!text) throw new Error(`docs/numbers.md has no section "${heading}"`);
  return text;
};
// The mean in one column (from 1, the first behind the name) of the row that begins with this name
const figure = (heading: string, name: string, column = 1) => {
  const row = section(heading)
    .split('\n')
    .find((line) => line.startsWith(`| ${name} |`));
  const value = row?.split('|')[column + 1]?.trim().split(' / ')[0];
  if (!value || !/^[\d.]+$/.test(value)) throw new Error(`docs/numbers.md has no number for "${name}" under "${heading}"`);
  return value;
};

const FRAMES = 'One new 1080p frame';
export const method = 'one-new-1080p-frame-ms';
const LEVELS = ['original weights', 'all/4', '720/4', '720/3', '480/3', '360/3']; // the columns of that table
const on = (device: string, level: string) => Number(figure(FRAMES, device, LEVELS.indexOf(level) + 1));

// A film in 4K on a GPU in a processor, what a phone takes in the player with 1080p, and the package for the command line under Windows, program and model
export const laptop4K = figure('In use', '4K, `720/3`, timed as the 1080p frames above', 2);
export const phoneWatts = figure('Power', "OnePlus 15, RIFE Kit's player, 1080p from 24 to 60, `720/4`, GPU and DSP, on battery");
export const packageSize = Number(figure('Sizes', 'download: program, with model')).toFixed(0);

// Other engines and rife.cpp on one graphics card
const QUADRO = 'Quadro RTX 6000, Vulkan';
export const compared = {
  others: ['ncnn', 'PyTorch', 'ONNX Runtime', 'ncnn, no Winograd', 'TensorRT']
    .map((name) => ({ name, ms: Number(figure('Beside other engines', name)) }))
    .sort((a, b) => b.ms - a.ms),
  same: on(QUADRO, 'original weights'),
  quality: on(QUADRO, '720/4'),
  balanced: on(QUADRO, '720/3'),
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
export const speeds = [QUADRO, 'Radeon 780M', 'Snapdragon 8 Elite Gen 5'].map((row) => ({ device: row.replace(', Vulkan', ''), ms: on(row, '720/3') }));

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
