import assert from 'node:assert/strict';
import { test } from 'node:test';
import { line, manual, nameOf, now } from '../dist/words.js';

const playing = { visible: true, late: 0, shown: 36, given: 24, rate: 60, level: '720/4', ms: 5.84, source: 23.98, enough: false, settled: true };
const video = { paused: false, readyState: 4 };
const frames = (more, state) => now({ ...playing, ...more }, { ...video, ...state }, 'balanced');

test('every state has its text in both languages', () => {
  for (const [state, zh, en] of [
    [frames(), '24 → 60 帧/秒 · 平衡 · 720 行 4 级 · 5.8 毫秒', '24 → 60 fps · Balanced · 720 lines, block 4 · 5.8 ms'],
    [
      now({ ...playing, level: 'all/4' }, video, 'all/4'),
      '24 → 60 帧/秒 · 手动 · 全部行 4 级 · 5.8 毫秒',
      '24 → 60 fps · By hand · All lines, block 4 · 5.8 ms',
    ],
    [
      frames({ shown: 20, late: 0.3 }),
      '24 → 44 帧/秒 · 平衡 · 720 行 4 级 · 5.8 毫秒 · 跟不上',
      '24 → 44 fps · Balanced · 720 lines, block 4 · 5.8 ms · Too slow',
    ],
    [{ is: 'preparing' }, '补帧准备中', 'Preparing new frames'],
    [{ is: 'preparing', done: 12, needed: 47 }, '补帧准备中 · 编译 12 / 47', 'Preparing new frames · Compiling 12 / 47'],
    [{ is: 'waiting' }, '正在等这个网页出现视频', 'Waiting for a video on this page'],
    [{ is: 'paused' }, '已暂停，显示原片', 'Paused, original picture'],
    [{ is: 'loading' }, '视频正在加载', 'The video is loading'],
    [{ is: 'enough', source: 59.94 }, '影片本来就有 60 帧/秒，不用补帧', 'The film already has 60 fps, nothing to add'],
    [{ is: 'few' }, '视频不到 10 帧/秒，按原样播放', 'The video has fewer than 10 fps, playing without new frames'],
    [{ is: 'protected' }, '视频受版权保护，无法补帧', 'This video is protected against copying, no new frames'],
    [
      { is: 'unreadable' },
      '这个网站不让别的网页读取它的视频，不能补帧，按原样播放',
      'The site does not let other pages read this video, playing without new frames',
    ],
    [{ is: 'insecure' }, '这个网页没有用 https，浏览器不允许补帧', 'This page does not use https, so the browser allows no new frames'],
    [
      { is: 'too_slow', ms: 41.3 },
      '这块显卡放这个视频太慢（一个新画面 41 毫秒），按原样播放',
      'This GPU is too slow for this video (41 ms per frame), playing without new frames',
    ],
    [{ is: 'failed', message: 'device lost' }, '补帧出错了，按原样播放: device lost', 'New frames failed, playing without them: device lost'],
  ]) {
    assert.equal(line(state, 'zh'), zh);
    assert.equal(line(state, 'en'), en);
  }
  assert.match(line({ is: 'no_webgpu' }, 'zh'), /WebGPU/);
});

test('a small video gets the rate alone, and that the GPU is too slow', () => {
  assert.equal(line(frames(), 'zh', 'rates'), '24 → 60 帧/秒');
  assert.equal(line(frames({ shown: 20, late: 0.3 }), 'en', 'rates'), '24 → 44 fps · Too slow');
});

test('beside the presets the level stands with the rate, and a level by hand is named as such', () => {
  assert.equal(line(frames(), 'zh', 'level'), '24 → 60 帧/秒 · 720 行 4 级');
  assert.equal(manual('zh', '720/4'), '手动 · 720 行 4 级');
  assert.equal(manual('zh', 'balanced'), undefined);
  assert.equal(frames().allowed, 1000 / 60);
});

test('what is seen follows from what the player says', () => {
  const original = { visible: false, shown: 0, given: 0 };
  assert.equal(frames({ shown: 34 }).seen, 60); // counted over two seconds
  assert.equal(frames({ late: 0.3, settled: false }).slow, false); // the compiler is still at work
  assert.equal(frames({ shown: 0, given: 0 }), undefined); // the first picture is on its way
  assert.equal(frames(original, { paused: true }).is, 'paused');
  assert.equal(frames({ ...original, source: 60, enough: true }).is, 'enough');
  assert.equal(frames({ ...original, source: 6 }).is, 'few');
  assert.equal(frames(original, { readyState: 2 }).is, 'loading');
  assert.equal(frames(original), undefined); // a jump
});

test('levels have the names of RIFE Kit', () => {
  assert.equal(nameOf('zh', 'smooth'), '流畅');
  assert.equal(nameOf('en', '360/3'), '360 lines, block 3');
});
