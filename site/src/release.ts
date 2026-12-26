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

// The measured times of docs/levels.md, ms between two frames of a film
const table = levels.split('## In a film, on three devices\n')[1]?.split('\n## ')[0] ?? '';
export const speeds = [...table.matchAll(/^\| (.+?) \| ([\d.]+) \| ([\d.]+) \|$/gm)].map(([, device, mean, p99]) => ({
  device: device!,
  mean: Number(mean),
  p99: Number(p99),
}));
export const between = Number(/there are ([\d.]+)\./.exec(table)?.[1]);
export const measured = /All measured, (\d{4}-\d\d-\d\d);/.exec(table)?.[1] ?? '';
if (!speeds.length || !between || !measured) throw new Error('docs/levels.md has no times "In a film, on three devices"');

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
