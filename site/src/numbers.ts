import { readFileSync } from 'node:fs';

const numbers = readFileSync('../docs/numbers.md', 'utf8');

// Every figure on the page is in docs/numbers.md; FPS counts only new frames at full load
const section = (heading: string) => {
  const text = numbers.split('\n## ').find((part) => part.startsWith(heading));
  if (!text) throw new Error(`docs/numbers.md has no section "${heading}"`);
  return text;
};
// The value in one column (from 1, the first behind the name) of the row that begins with this name
const figure = (heading: string, name: string, column = 1) => {
  const row = section(heading)
    .split('\n')
    .find((line) => line.startsWith(`| ${name} |`));
  const value = row?.split('|')[column + 1]?.trim().split(' / ')[0];
  if (!value || !/^[\d.]+$/.test(value)) throw new Error(`docs/numbers.md has no number for "${name}" under "${heading}"`);
  return value;
};

export const method = 'full-speed-fps';
// A device has its rows in one format, which stands between video and level
const measured = (device: string, level: string, video = '1080p') => {
  const begin = `| ${device} | ${video} | `;
  const formats = ['4:2:0', '4:4:4', 'RGB'].filter((format) => numbers.includes(`\n${begin}${format} | ${level} |`));
  if (formats.length !== 1) throw new Error(`docs/numbers.md has ${formats.length} rows that begin with "${begin}" for ${level}`);
  return Number(figure('Full speed', `${device} | ${video} | ${formats[0]} | ${level}`, 4));
};

const QUADRO = 'Quadro RTX 6000';
const RADEON = 'Radeon 780M';
export const laptop4K = String(measured(RADEON, '720-5', '4K'));
export const phoneWatts = figure('Power', "OnePlus 15, RIFE Kit's player, 1080p from 24 to 60, `720-5`, GPU and DSP, on battery", 2);
export const packageSize = Number(figure('Sizes', 'download: program, with model')).toFixed(0);

export const compared = {
  others: ['ncnn', 'PyTorch', 'ONNX Runtime', 'ncnn, no Winograd', 'TensorRT']
    .map((name) => ({ name, fps: measured(name, 'original', '1080p') }))
    .sort((a, b) => a.fps - b.fps),
  tensorRT: measured('TensorRT', 'original'),
  same: measured(QUADRO, 'original'),
  quality: measured(QUADRO, '720-5'),
  balanced: measured(QUADRO, '720-4'),
};

// The three presets as they are where nobody has timed the GPU (docs/levels.md)
export const presets = (
  [
    [360, 4],
    [720, 4],
    [720, 5],
  ] as const
).map(([lines, runs]) => ({ lines, runs, fps: measured(RADEON, `${lines}-${runs}`) }));

// The second of them on three devices
export const speeds = [QUADRO, RADEON, 'Snapdragon 8 Elite Gen 5'].map((device) => ({ device, fps: measured(device, '720-4') }));
