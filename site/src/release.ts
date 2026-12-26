// What the page announces, read when it is built: nothing of it is typed into the page.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createMarkdownProcessor } from '@astrojs/markdown-remark';
import catalog from '../../models/models.json';
import android from '../../docs/android.md?raw';
import notes from '../../docs/kit_release_notes.md?raw';
import vulkan from '../../docs/vulkan.md?raw';
import readme from '../../README.md?raw';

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

// Every time on the page is that of ONE new frame, in ms, mean
const found = (text: string, what: RegExp, where: string) => {
  const all = what.exec(text)?.slice(1);
  if (!all) throw new Error(`${where} has no ${what}`);
  return all as [string, ...string[]];
};
const time = (text: string, what: RegExp, where: string) => Number(found(text, what, where)[0]);

// A film in 4K on a GPU in a processor, 720 lines, block 3, and what a phone takes in a player that fills in 1080p
export const laptop4K = found(vulkan, /4K frames on the 780M, one new frame: [\d.]+ ms at 480 lines and block 3, ([\d.]+) at 720/, 'docs/vulkan.md')[0];
export const phoneWatts = found(android, /\| 1080p \(1920 x 800\) \| 700 MHz \|[^|]*\|[^|]*\| ([\d.]+) \|/, 'docs/android.md')[0];

// Other programs and rife.cpp on one graphics card
const against = found(vulkan, /## (Beside other engines on one card[^\n]*\n[\s\S]*?)\n## /, 'docs/vulkan.md')[0];
export const againstAnchor = against
  .split('\n')[0]!
  .toLowerCase()
  .replace(/[^\w -]/g, '')
  .replaceAll(' ', '-');
const [original, bundled] = against.split('**the bundled model') as [string, string];
const row = (name: string) => new RegExp(`^\\| ${name}[^|]*\\|[^|]*\\|[^|]*\\| ([\\d.]+) \\|`, 'm');
export const compared = {
  others: ['ncnn', 'PyTorch', 'ONNX Runtime', 'TensorRT'].map((name) => ({ name, ms: time(original, row(name), 'docs/vulkan.md') })),
  same: time(original, row('rife.cpp'), 'docs/vulkan.md'),
  quality: time(bundled, row('rife.cpp, Vulkan, `720/4`'), 'docs/vulkan.md'),
  balanced: time(bundled, row('rife.cpp, Vulkan, `720/3`'), 'docs/vulkan.md'),
};
if (compared.others.at(-1)!.ms < 2 * compared.same) throw new Error('the page says more than twice as fast as TensorRT');

// The three presets as they are where nobody has timed the GPU (docs/levels.md), on the first device of the table in README.md
if (!/^\| `level` \| Radeon 780M[^|]*\| Quadro RTX 6000/m.test(readme)) throw new Error('the table of times in README.md has other columns');
export const presets = (
  [
    [360, 3],
    [720, 3],
    [720, 4],
  ] as const
).map(([lines, block]) => ({
  lines,
  block,
  ms: time(readme, new RegExp(`^\\| \`${lines}/${block}\`.*?\\| ([\\d.]+) \\|`, 'm'), 'README.md'),
}));

// The second of them on three devices, the time of the GPU alone in all three
export const speeds = [
  { device: 'Quadro RTX 6000', ms: time(readme, /^\| `720\/3` \|[^|]*\| ([\d.]+) \|/m, 'README.md') },
  { device: 'Radeon 780M', ms: presets[1]!.ms },
  { device: 'Snapdragon 8 Elite Gen 5', ms: time(vulkan, /^\| 720 lines, block 3 \| [\d. /]+ \| [\d. /]+ \| ([\d.]+) \|$/m, 'docs/vulkan.md') },
];

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
