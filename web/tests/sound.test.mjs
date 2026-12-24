import assert from 'node:assert/strict';
import test from 'node:test';
import { Sound } from '../dist/sound.js';

// An AudioContext with a clock that the test moves, whose device says that it takes `outputLatency`
class Context {
  state = 'running';
  outputLatency = 0;
  getOutputTimestamp = () => ({ contextTime: this.currentTime - this.outputLatency, performanceTime: this.begun ? performance.now() : 0 });
  begun = true;
  currentTime = 0;
  events = [];
  constructor() {
    const param = { events: this.events };
    param.cancelScheduledValues = () => (this.events.length = 0);
    param.setValueAtTime = (value, at) => this.events.push({ value, at });
    param.linearRampToValueAtTime = param.setValueAtTime;
    Object.defineProperty(param, 'value', { get: () => this.value });
    this.delayTime = param;
  }
  last = 0;
  get value() {
    const [a, b] = this.events;
    if (!a) return this.last;
    if (!b || this.currentTime <= a.at) return (this.last = a.value);
    return (this.last = a.value + (b.value - a.value) * Math.min(1, (this.currentTime - a.at) / (b.at - a.at)));
  }
  createDelay = () => ({ delayTime: this.delayTime, connect: () => {} });
  createMediaElementSource = () => ({ connect: (to) => ({ ...to, connect: () => {} }) });
}
performance.now = () => 9000; // the two clocks run alike
Object.defineProperty(globalThis, 'navigator', { value: { userActivation: { hasBeenActive: true } }, configurable: true });

const listen = (device) => {
  const context = new Context();
  context.outputLatency = device;
  const sound = new Sound({}, () => context);
  let hold;
  const play = (seconds, picture = 0.06) => {
    let [least, most] = [Infinity, -Infinity];
    for (let i = 0; i < seconds * 25; ++i) {
      const before = context.value;
      context.currentTime += 0.04;
      const change = (context.value - before) / 0.04;
      [least, most] = [Math.min(least, change), Math.max(most, change)];
      hold = sound.follow(picture);
    }
    return { wait: +context.value.toFixed(3), hold: +hold.toFixed(3), least, most };
  };
  return { context, sound, play };
};

test('the sound waits for the picture, less what the device takes; if that is longer, the picture waits', () => {
  for (const [device, wait, hold] of [
    [0, 0.06, 0],
    [0.04, 0.02, 0],
    [0.2, 0, 0.14],
  ]) {
    const made = listen(device).play(3);
    assert.deepEqual([made.wait, made.hold], [wait, hold], `${device} s`);
  }
});

// Without us the element lets its sound start early by what the device reports, so sound and picture are apart by what it takes in truth less what it reports
test('sound and picture are as far apart as without us, also when the device reports nonsense', () => {
  for (const reported of [0, 0.04, 0.2])
    for (const takes of [0, 0.04, 0.2, 0.25]) {
      const picture = 0.06;
      const { wait, hold } = listen(reported).play(3, picture);
      const ours = wait + takes - (picture + hold);
      assert.ok(Math.abs(ours - (takes - reported)) < 0.001, `${reported} s reported, ${takes} s taken: ${ours}`);
    }
});

test('a device that has not begun yet takes nothing: the sound does not wait for the age of the page', () => {
  const { context, play } = listen(0);
  context.begun = false;
  assert.equal(play(0.2).wait, 0.06);
});

test('headphones on and off again: the sound moves without a jump in pitch', () => {
  const { context, play } = listen(0.016);
  assert.equal(play(3).wait, 0.044);
  context.outputLatency = 0.2;
  const on = play(10);
  assert.deepEqual([on.wait, on.hold], [0, 0.14]);
  context.outputLatency = 0.016;
  const off = play(10);
  assert.deepEqual([off.wait, off.hold], [0.044, 0]);
  for (const { least, most } of [on, off]) assert.ok(least > -0.0101 && most < 0.0101, `${least} to ${most}`);
});

test('what the device says trembles by a step: nothing moves', () => {
  const { context, play } = listen(0.04);
  play(2);
  for (let i = 0; i < 20; ++i) {
    context.outputLatency = i % 2 ? 0.048 : 0.04;
    const { least, most, hold } = play(0.2);
    assert.deepEqual([least, most, hold], [0, 0, 0]);
  }
});

test('afterwards the sound waits for nothing', () => {
  const { sound, context, play } = listen(0.016);
  play(3);
  sound.stop();
  context.currentTime += 10;
  assert.equal(context.value, 0);
});
