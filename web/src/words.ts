// What the bar over a video says (bar.ts): from what the player tells to a line of text
import { labels, type Language } from './labels.js';
import type { Status } from './player.js';
import { SLIDES } from './timing.js';

export type { Language } from './labels.js';

// What is seen now: new frames, or why the video is as it was
export type Now =
  | { is: 'new'; chosen: string; level: string; source: number; seen: number; ms: number; slow: boolean }
  | { is: 'preparing'; done?: number; needed?: number } // kernels
  | { is: 'waiting' | 'paused' | 'loading' | 'few' | 'protected' | 'unreadable' | 'insecure' | 'no_webgpu' }
  | { is: 'enough'; source: number }
  | { is: 'too_slow'; ms: number }
  | { is: 'failed'; message: string };

// Beside the texts of RIFE Kit
const OWN = {
  en: {
    waiting: 'Waiting for a video on this page',
    paused: 'Paused, original picture',
    loading: 'The video is loading',
    few: 'The video has fewer than 10 fps, playing without new frames',
    protected: 'This video is protected against copying, playing without new frames',
    insecure: 'This page does not use https, so the browser allows no new frames',
    too_slow: 'This GPU is too slow for this video ({ms} ms per frame), playing without new frames',
    newFrames: 'New frames',
    turnOff: 'Turn off',
    open: 'Open RIFE',
  },
  zh: {
    waiting: '正在等这个网页出现视频',
    paused: '已暂停，显示原片',
    loading: '视频正在加载',
    few: '视频不到 10 帧/秒，按原样播放',
    protected: '这个视频有版权保护，不能补帧，按原样播放',
    insecure: '这个网页没有用 https，浏览器不允许补帧',
    too_slow: '这块显卡放这个视频太慢（一个新画面 {ms} 毫秒），按原样播放',
    newFrames: '补帧',
    turnOff: '关闭补帧',
    open: '打开 RIFE',
  },
};
const PRESETS: Record<string, string> = { smooth: 'smoothPreset', balanced: 'balanced', quality: 'quality' };
export const presets = Object.keys(PRESETS);
const FEW = 0.05; // of the pictures: two seconds are too short to count to the last one

export const languageOf = (code: string): Language => (code.startsWith('zh') ? 'zh' : 'en');

export function say(language: Language, name: string, values: Record<string, string | number> = {}): string {
  const texts: Record<string, string> = { ...labels[language], ...OWN[language] };
  return texts[name].replace(/\{(\w+)\}/g, (_, key: string) => `${values[key]}`);
}

// `balanced`, or a level by name: `720/4`
export function nameOf(language: Language, level: string): string {
  if (level in PRESETS) return say(language, PRESETS[level]);
  const [lines, block] = level.split('/');
  return lines === 'all' ? say(language, 'levelAll', { block }) : say(language, 'levelLines', { lines, block });
}

// undefined: a moment between two states, or nothing is known yet
export function now(status: Status, { paused, readyState }: Pick<HTMLVideoElement, 'paused' | 'readyState'>, chosen: string): Now | undefined {
  const { visible, given, rate, level, ms, source, enough } = status;
  if (visible) {
    if (!status.shown || !rate) return undefined;
    const seen = status.shown + given;
    return { is: 'new', chosen, level, source, seen: seen < (1 - FEW) * rate ? seen : rate, ms, slow: status.settled && status.late > FEW };
  }
  if (paused) return { is: 'paused' };
  if (enough) return { is: 'enough', source };
  if (source > 0 && source <= 1 / SLIDES) return { is: 'few' };
  return readyState < 3 ? { is: 'loading' } : undefined;
}

// short: for a small video
export function line(now: Now, language: Language, short = false): string {
  const t = (name: string, values?: Record<string, string | number>) => say(language, name, values);
  switch (now.is) {
    case 'new': {
      const rate = t('rateChange', { source: Math.round(now.source), shown: Math.round(now.seen) });
      const chosen = now.chosen in PRESETS ? nameOf(language, now.chosen) : t('byHand');
      const all = [rate, chosen, nameOf(language, now.level), t('milliseconds', { ms: now.ms.toFixed(1) })];
      return [...(short ? [rate] : all), ...(now.slow ? [t('tooSlow')] : [])].join(' · ');
    }
    case 'preparing':
      return [t('preparing'), ...(now.needed ? [t('compiling', { done: now.done!, needed: now.needed })] : [])].join(' · ');
    case 'enough':
      return t('enough', { fps: Math.round(now.source) });
    case 'too_slow':
      return t('too_slow', { ms: Math.round(now.ms) });
    case 'failed':
      return `${t('notSmooth')}: ${now.message}`;
    case 'unreadable':
      return t('errorNotReadable');
    case 'no_webgpu':
      return t('errorNoWebGpu');
    default:
      return t(now.is);
  }
}
