// What the panel and the ball of the extension (panel.ts, ball.ts) say: from what the player tells to a line of text
import { labels, type Language } from './labels.js';
import type { Status } from './player.js';
import type { Shortfall } from './shortfall.js';
import { SLIDES } from './timing.js';

export type { Language } from './labels.js';

// What is seen now: new frames, or why the video is as it was
export type Now =
  | { is: 'new'; chosen: string; level: string; source: number; seen: number; ms: number; allowed: number; slow: boolean; apart: boolean }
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
    protected: 'This video is protected against copying, no new frames',
    insecure: 'This page does not use https, so the browser allows no new frames',
    too_slow: 'This GPU is too slow for this video ({ms} ms per frame), playing without new frames',
    addFrames: 'Add frames',
    none: 'There is no video on this page',
    closed: 'Does not work on this page',
    elsewhere: 'The video belongs to another site, {host}',
    allow: 'Allow',
    late: 'The sound may stay late until the page is loaded again',
    unmeasured: 'This device has not been measured yet',
    perFrame: 'GPU per new frame',
    apart: 'in a worker',
    inPage: 'in the page',
    itself: 'Start by itself on this site',
    floating: 'Floating ball',
    hideHere: 'Hide on this page',
    never: 'Never show the ball',
    hidden: 'The ball is hidden on this page',
  },
  zh: {
    waiting: '正在等这个网页出现视频',
    paused: '已暂停，显示原片',
    loading: '视频正在加载',
    few: '视频不到 10 帧/秒，按原样播放',
    protected: '视频受版权保护，无法补帧',
    insecure: '这个网页没有用 https，浏览器不允许补帧',
    too_slow: '这块显卡放这个视频太慢（一个新画面 {ms} 毫秒），按原样播放',
    addFrames: '补帧',
    none: '这个页面没有视频',
    closed: '在这个页面上不能用',
    elsewhere: '视频来自另一个网站 {host}',
    allow: '允许',
    late: '声音可能会晚一点，重新加载页面后恢复',
    unmeasured: '这台设备还没有测速',
    perFrame: '显卡做一个新画面',
    apart: '独立线程',
    inPage: '网页线程',
    itself: '在这个网站自动开启',
    floating: '悬浮球',
    hideHere: '在这个页面隐藏',
    never: '不再显示悬浮球',
    hidden: '悬浮球已在这个页面隐藏',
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
  const blocks = +block + 1; // counted from 0
  return lines === 'all' ? say(language, 'levelAll', { blocks }) : say(language, 'levelLines', { lines, blocks });
}

// `By hand · 720 lines, 5 blocks`; undefined for a preset
export const manual = (language: Language, level: string): string | undefined =>
  level in PRESETS ? undefined : `${say(language, 'byHand')} · ${nameOf(language, level)}`;

// Why new frames are missing
const MISSING: Record<Shortfall, string> = { videos: 'videosTooMuch', level: 'levelTooMuch', late: 'framesLate' };
export const missing = (language: Language, why: Shortfall): string => say(language, MISSING[why]);

// undefined: nothing is known yet
export function now(status: Status, { paused, ended }: Pick<HTMLVideoElement, 'paused' | 'ended'>, chosen: string): Now | undefined {
  const { visible, served, rate, level, ms, source, enough } = status;
  if (visible) {
    if (!served || !rate) return undefined;
    return {
      is: 'new',
      chosen,
      level,
      source,
      seen: status.settled && served < (1 - FEW) * rate ? served : rate, // while the compiler works it is not the final rate
      ms,
      allowed: 1000 / rate,
      slow: status.settled && status.late > FEW,
      apart: status.apart,
    };
  }
  if (paused || ended) return { is: 'paused' };
  if (enough) return { is: 'enough', source };
  if (source > 0 && source <= 1 / SLIDES) return { is: 'few' };
  return { is: 'loading' }; // or a jump, or the end of its pictures before that of its sound
}

const rates = (now: Now & { is: 'new' }, language: Language): string =>
  say(language, 'rateChange', { source: Math.round(now.source), shown: Math.round(now.seen) });

// Beside the presets and the time, which the panel shows by themselves
export function line(now: Now, language: Language): string {
  const t = (name: string, values?: Record<string, string | number>) => say(language, name, values);
  switch (now.is) {
    case 'new':
      return [rates(now, language), nameOf(language, now.level), ...(now.slow ? [t('tooSlow')] : [])].join(' · ');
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

// The ball says it alone: `24 → 60 fps · Balanced`, or why there are no new frames
export const message = (now: Now, language: Language): string =>
  now.is === 'new' ? `${rates(now, language)} · ${now.chosen in PRESETS ? nameOf(language, now.chosen) : say(language, 'byHand')}` : line(now, language);
