// Holds the sound of a video element back, as long as its new picture is late.
interface Line {
  context: AudioContext;
  delay: DelayNode;
}
const lines = new WeakMap<HTMLVideoElement, Line>(); // an element can be connected once, and stays so

// Only after a click or key in the page: before, browsers let no AudioContext run, and the element would fall silent. seconds: 0 takes the delay away
export function delaySound(video: HTMLVideoElement, seconds: number): void {
  let line = lines.get(video);
  if (!line) {
    if (!seconds || !navigator.userActivation?.hasBeenActive) return;
    const context = new AudioContext({ latencyHint: 'playback' });
    const delay = context.createDelay(1);
    try {
      context.createMediaElementSource(video).connect(delay).connect(context.destination);
    } catch {
      void context.close(); // the page does something with the sound itself: it stays as it is
      return;
    }
    line = { context, delay };
    lines.set(video, line);
  }
  if (line.context.state === 'suspended') void line.context.resume();
  if (line.delay.delayTime.value !== seconds) line.delay.delayTime.value = seconds;
}
