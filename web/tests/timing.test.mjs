import assert from 'node:assert/strict';
import test from 'node:test';
import { Beat, Delay, every, MediaClock, Phase, Slack, refreshRate, shownAt, Turns, worthwhile } from '../dist/timing.js';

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
  // On the way to full screen most pictures are late, and the screen is still the same
  const late = [16.7, 50, 33.3, 16.7, 50, 66.7, 16.7, 33.3];
  assert.equal(Math.round(refreshRate(late.reduce((all, gap) => [...all, all.at(-1) + gap], [0]))), 60);
});

// What becomes of 10 s when the page is asked for a picture after these gaps in turn, in pictures of the screen: ours per second, those that were missed, ms between ours
function beats(refresh, gaps) {
  const beat = new Beat();
  const times = [];
  let missed = 0;
  for (let i = 0, picture = 0; picture < 10 * refresh; ++i) {
    picture += gaps[i % gaps.length];
    const now = (1000 * picture) / refresh;
    const due = beat.due(now, true);
    if (due && now > 2000) (times.push(now), (missed += due - 1));
  }
  return { rate: times.length / 8, missed: missed / 8, gaps: times.slice(1).map((t, i) => t - times[i]) };
}
const near = (x, y, by = 1) => assert.ok(Math.abs(x - y) <= by, `${x} and not ${y}`);

test('a page that is not asked for every picture of the screen still shows as many of ours as it can', () => {
  for (const [refresh, rate] of [
    [60, 60],
    [59.94, 60],
    [120, 60],
    [119.88, 60],
    [144, 72],
  ]) {
    const { rate: ours, missed, gaps } = beats(refresh, [1]);
    near(ours, rate);
    assert.equal(missed, 0);
    assert.ok(Math.max(...gaps) < 17);
  }
  near(beats(120, [1, 2]).rate, 60); // 80 per second: every second one would be 40
  near(beats(120, [1, 1, 2]).rate, 60, 2);
  near(beats(120, [2]).rate, 60);
  // As a page with 90 moving texts over a video is asked: 52 per second
  const busy = beats(120, [1, 2, 4, 1, 3, 3, 2, 1, 4, 2]);
  near(busy.rate, 48, 2);
  near(busy.rate + busy.missed, 60, 1.5);
});

test('turns that passed while nobody saw the page are not missed', () => {
  const beat = new Beat();
  beat.due(0, true);
  assert.equal(beat.due(60000, true), 1);
  assert.equal(beat.due(60050, true), 3);
});

test('turns at which the picture rightly stays are served', () => {
  const turns = new Turns();
  turns.begin(0);
  // Drawn on twos: every second frame of the video is the one before it
  for (let i = 0; i < 180; ++i) turns.add((i * 1000) / 60, i % 5 === 0 ? 'given' : i % 5 < 3 ? 'new' : 'kept', 7);
  assert.equal(Math.round(turns.over(3000).served), 60);
  assert.equal(turns.over(3000).late, 0);
  for (let i = 180; i < 300; ++i) turns.add((i * 1000) / 60, i % 4 ? 'new' : i % 8 ? 'missed' : 'behind', 9);
  const now = turns.over(5000);
  assert.ok(Math.abs(now.late - 0.25) < 0.01 && Math.abs(now.served - 45) < 1 && now.ms === 9);
  for (let i = 300; i < 480; ++i) turns.add((i * 1000) / 60, 'kept');
  assert.equal(turns.over(8000).ms, 9); // of the last new frame
  assert.deepEqual([turns.over(8000).missed, turns.over(8000).behind], [15, 15]); // since the start
  assert.deepEqual(now.turns, { drawn: 45, kept: 0, missed: 7.5, behind: 7.5 });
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

test('frames that a busy page was not told of change neither the delay nor the rate', () => {
  const delay = new Delay();
  for (let i = 0; i < 12; ++i) delay.arrived(i / 24);
  const { seconds, rate } = delay;
  for (let i = 0; i < 12; ++i) delay.arrived((13 + 3 * i) / 24, i ? 3 : 2);
  assert.ok(Math.abs(delay.seconds - seconds) < 1e-9 && Math.abs(delay.rate - rate) < 1e-6);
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

// Plays frames of one rate on a screen of another for some seconds, as the player does. Returns the share of pictures that are frames of the video, and the smallest and
// largest step of the picture in steps of the screen, after the first second
function played(rate, refresh, seconds, start) {
  const phase = new Phase();
  const step = 1 / refresh;
  let [given, all, last, least, most] = [0, 0, undefined, Infinity, 0];
  for (let i = 0; i < seconds * refresh; ++i) {
    const now = i * step + start;
    const newest = Math.floor(now * rate);
    const frames = [2, 1, 0].map((k) => ({ id: newest - k, time: (newest - k) / rate, change: 'follows' }));
    const time = now - 1.5 / rate - phase.seconds;
    const what = shownAt(frames, time);
    assert.ok(what && time <= frames[2].time, `${rate} on ${refresh}: no frame at ${now}`);
    phase.shown(frames, time, step, 1 / rate);
    if (i > refresh) {
      ++all;
      given += 'frame' in what;
      [least, most] = [Math.min(least, (time - last) / step), Math.max(most, (time - last) / step)];
    }
    last = time;
  }
  return { given: given / all, least, most };
}

test('frames of the video are shown as they are whenever the rates allow it', () => {
  for (const [rate, refresh, share] of [
    [30, 60, 1 / 2],
    [24, 60, 1 / 5],
    [25, 60, 1 / 12],
    [24, 72, 1 / 3],
    [30, 50, 1 / 5],
  ])
    for (const start of [2.001, 2.0052, 2.0083, 2.0141]) {
      const { given, least, most } = played(rate, refresh, 5, start);
      assert.ok(given > share - 0.02, `${rate} on ${refresh}: ${given}`);
      assert.ok(least > 0.97 && most < 1.03, `${rate} on ${refresh}: steps ${least} to ${most}`);
    }
});

test('rates that nearly fit never make the picture jump', () => {
  for (const [rate, refresh] of [
    [24 / 1.001, 60],
    [30 / 1.001, 60],
    [30, 59.94],
    [48, 60],
    [50, 60],
  ]) {
    const { least, most } = played(rate, refresh, 60, 2.004);
    assert.ok(least > 0.97 && most < 1.03, `${rate} on ${refresh}: steps ${least} to ${most}`);
  }
});

test('new frames are for videos between 10 frames per second and the rate of the screen', () => {
  for (const [rate, speed, shown, worth] of [
    [24, 1, 60, true],
    [50, 1, 60, true],
    [60, 1, 60, false],
    [59.94, 1, 60, false],
    [30, 2, 60, false],
    [30, 1.5, 60, true],
    [60, 0.5, 60, true],
    [5, 1, 60, false], // slides: the picture would be far behind
    [15, 1, 60, true],
  ])
    assert.equal(worthwhile(1 / rate / speed, 1 / shown), worth, `${rate} frames per second at speed ${speed}`);
});

test('the rate of a video is known from times in ms, also where a frame was left out', () => {
  for (const rate of [24, 25, 30, 60]) {
    const delay = new Delay();
    assert.equal(delay.rate, 0);
    for (let i = 0; i < 40; ++i) if (i !== 36) delay.arrived(Math.round((1000 * i) / rate) / 1000);
    assert.equal(Math.round(delay.rate), rate);
  }
});

test('a phone gets pictures no larger than its screen, others those of the video', async () => {
  const { sizeOf } = await import('../dist/player.js');
  const phone = { width: 1170, height: 2532 };
  for (const [video, screen, lines, wanted] of [
    [[3840, 2160], undefined, undefined, [3840, 2160]],
    [[3840, 2160], phone, undefined, [2080, 1170]],
    [[2160, 3840], phone, undefined, [1170, 2080]],
    [[1920, 1080], phone, undefined, [1920, 1080]],
    [[1920, 856], phone, 720, [1614, 720]],
  ]) {
    const { width, height } = sizeOf(...video, screen, lines);
    assert.deepEqual([width, height], wanted);
  }
});

test('the picture goes further behind for a page that is held up again and again, and only then', () => {
  // Frames of 25 per second, for some seconds; the page has no turn for `held` ms every `each` ms
  const after = (seconds, { held = 0, each = 500, may = true, slack = new Slack(), from = 0 } = {}) => {
    let newest = from;
    for (let now = from; now < from + 1000 * seconds; ++now) {
      if (now % each >= held && now - newest >= 40) {
        slack.arrived(now, (now - newest) / 1000);
        newest = now - (now % 40);
      }
      slack.follow(now, 0.06, 0.04, may, 0.001);
    }
    return slack;
  };
  assert.equal(after(20).seconds, 0);
  assert.equal(after(20, { held: 15 }).seconds, 0);
  assert.equal(after(9, { held: 150, each: 60000 }).seconds, 0); // once
  assert.equal(after(30, { held: 150, may: false }).seconds, 0);
  const slack = after(5, { held: 150 });
  assert.ok(slack.seconds > 0.04 && slack.seconds < 0.051, `${slack.seconds}`); // 1% slower than the video
  after(20, { held: 150, slack, from: 5000 });
  assert.ok(slack.seconds > 0.1 && slack.seconds < 0.2, `${slack.seconds}`);
  assert.equal(after(40, { slack, from: 25000 }).seconds, 0);
  assert.equal(after(60, { held: 450 }).seconds, Slack.MOST);
});

test('a network stays open for the next video if it has the same shape and is not much smaller', async () => {
  const { holds } = await import('../dist/player.js');
  const open = { width: 720, height: 1280 };
  const next = (width, height) => holds(open, { width, height });
  assert.equal(next(720, 1280), true);
  assert.equal(next(576, 1024), true);
  assert.equal(next(1080, 1920), false); // would lose lines
  assert.equal(next(360, 640), false); // work for nothing
  assert.equal(next(720, 960), false);
  assert.equal(next(1280, 720), false);
});
