import assert from 'node:assert/strict';
import test from 'node:test';
import { Delay, every, MediaClock, refreshRate, shownAt } from '../dist/timing.js';

test('new frames come at the rate nearest to 60 that divides the screen', () => {
  for (const [refresh, shown] of [
    [60, 60],
    [59.94, 59.94],
    [120, 60],
    [240, 60],
    [144, 72],
    [100, 50],
    [165, 55],
    [90, 90],
    [75, 75],
    [50, 50],
    [30, 30],
  ])
    assert.equal(refresh / every(refresh), shown, `${refresh} Hz`);
});

test('one late picture does not change the refresh rate', () => {
  assert.equal(Math.round(refreshRate([0, 16.7, 33.3, 50, 83.3, 100, 116.7])), 60);
});

test('the clock runs evenly although frames are told in steps of the screen', () => {
  const clock = new MediaClock();
  const errors = [];
  for (let i = 0; i < 240; ++i) {
    const now = Math.ceil((i / 24) * 60 - 1e-6) * (1000 / 60);
    clock.told(i / 24, now, 1);
    if (i > 100) errors.push(clock.at(now) - now / 1000);
  }
  assert.ok(Math.max(...errors) - Math.min(...errors) < 0.0015);
});

test('the clock follows a seek and another speed at once', () => {
  const clock = new MediaClock();
  clock.told(1, 1000, 1);
  clock.told(60, 1040, 1);
  assert.equal(clock.at(1040), 60);
  clock.told(60.1, 1090, 2);
  assert.ok(Math.abs(clock.at(1190) - 60.3) < 1e-9);
});

test('what is shown between frames', () => {
  const frames = [
    { id: 1, time: 1 },
    { id: 2, time: 1.04, change: 'follows' },
    { id: 3, time: 1.08, change: 'same' },
    { id: 4, time: 1.12, change: 'cut' },
  ];
  const at = (time) => {
    const s = shownAt(frames, time);
    return !s ? 'nothing' : s.frame ? s.frame.id : `${s.a.id}-${s.b.id} ${s.t.toFixed(2)}`;
  };
  for (const [time, shown] of [
    [0.9, 'nothing'],
    [1, 1],
    [1.001, 1],
    [1.02, '1-2 0.50'],
    [1.039, 2],
    [1.06, 2],
    [1.09, 3],
    [1.11, 4],
    [1.3, 4],
  ])
    assert.equal(at(time), shown, `${time}`);
  assert.equal(shownAt([], 1), undefined);
});

test('the delay is that of the usual gap: one hiccup or a pause does not move the picture', () => {
  const delay = new Delay();
  let time = 0;
  const run = (gap, n) => {
    for (let i = 0; i < n; ++i) delay.arrived((time += gap));
    return delay.seconds;
  };
  const film = run(1 / 24, 12);
  run(0.1, 1);
  run(5, 1);
  assert.equal(run(1 / 24, 3), film);
  assert.ok(run(1 / 30, 12) < film, 'another rate is followed');
});

// Frames arrive up to `early` of a gap too soon or too late, and at every moment the two around the shown time have to be among the last three
test('three frames are enough at every rate, also when they come unevenly', () => {
  for (const rate of [15, 24, 25, 30, 48, 50]) {
    const delay = new Delay();
    const frames = [];
    for (let i = 0; i < 40; ++i) {
      const arrives = (n) => (n + (n % 2 ? 0.4 : -0.4)) / rate;
      frames.push({ id: i, time: i / rate, change: 'follows' });
      if (frames.length > 3) frames.shift();
      delay.arrived(i / rate);
      if (i < 12) continue;
      for (const now of [arrives(i), (arrives(i) + arrives(i + 1)) / 2, arrives(i + 1) - 1e-6]) {
        const at = now - delay.seconds;
        assert.ok(frames[0].time <= at && at <= frames[2].time, `${rate} frames per second, frame ${i}`);
      }
    }
  }
});
