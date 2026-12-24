// What the page announces, read when it is built: nothing of it is typed into the page.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createMarkdownProcessor } from '@astrojs/markdown-remark';
import catalog from '../../models/models.json';
import levels from '../../docs/levels.md?raw';
import notes from '../../docs/kit_release_notes.md?raw';

export type Language = 'zh' | 'en';
export interface File {
  name: string;
  address: string;
  bytes: number;
  sha256: string;
}

// The folder `files` of the site: kit-v<version> with the packages of RIFE Kit, models-<date>
const folder = resolve(process.env['RIFE_FILES'] ?? 'RIFE_FILES is not set');
const newest = readdirSync(folder)
  .filter((name) => /^kit-v\d/.test(name))
  .sort((a, b) => a.localeCompare(b, 'en', { numeric: true }))
  .at(-1);
if (!newest) throw new Error(`no packages of RIFE Kit in ${folder}`);

export const version = newest.slice('kit-v'.length);
const packages: File[] = readdirSync(join(folder, newest)).map((name) => {
  const data = readFileSync(join(folder, newest, name));
  return { name, address: `/files/${newest}/${name}`, bytes: data.length, sha256: createHash('sha256').update(data).digest('hex') };
});
const ending = (end: string) => packages.find(({ name }) => name.startsWith('RIFE-Kit-') && name.endsWith(end));

export const programs = { setup: ending('-setup.exe'), portable: ending('-portable.zip'), android: ending('.apk') };
if (!programs.setup || !programs.portable) throw new Error(`the packages for Windows are missing in ${join(folder, newest)}`);
export const sources = packages.filter(({ name }) => name.includes('-mpv-sources'));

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

// The measured times of docs/levels.md, ms between two frames of a film
const table = levels.split('## In a film, on three devices\n')[1]?.split('\n## ')[0] ?? '';
export const speeds = [...table.matchAll(/^\| (.+?) \| ([\d.]+) \| ([\d.]+) \|$/gm)].map(([, device, mean, p99]) => ({
  device: device!,
  mean: Number(mean),
  p99: Number(p99),
}));
export const between = Number(/there are ([\d.]+)\./.exec(table)?.[1]);
if (!speeds.length || !between) throw new Error('docs/levels.md has no times "In a film, on three devices"');

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
