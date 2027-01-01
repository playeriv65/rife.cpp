// What the page announces, read when it is built: nothing of it is typed into the page.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createMarkdownProcessor } from '@astrojs/markdown-remark';
import catalog from '../../models/models.json';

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

// Where RIFE Kit runs in the browser: a folder of this site, or a site of its own
export const kit = process.env['RIFE_KIT'] ?? '/kit/';
