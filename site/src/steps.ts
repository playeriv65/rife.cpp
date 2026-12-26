// Slides that follow each other by themselves while they are in the middle of the window (Steps.astro). What a step looks like is up to the class that extends this one.
// Only the pause button stops them; a button of a step, an arrow key or a swipe goes to one, and they play on from there. With less motion wished for they start paused
export const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;

export abstract class Steps extends HTMLElement {
  private static inView: Steps[] = []; // the last that came into view plays
  private static turn() {
    const now = document.hidden ? undefined : Steps.inView.at(-1);
    for (const steps of document.querySelectorAll<Steps>('.steps')) steps.classList.toggle('seen', steps === now);
  }
  static {
    document.addEventListener('visibilitychange', () => Steps.turn());
  }

  protected readonly picture = this.querySelector<HTMLElement>('.frame')!;
  protected readonly buttons = [...this.querySelectorAll<HTMLElement>('[aria-pressed]')];
  protected at = this.buttons.findIndex((e) => e.ariaPressed === 'true');

  // The step `at` instead of `was`, which can be the same
  protected abstract changed(was: number): void;

  // Whether the time of a step runs: it does not when paused in the middle of it, but one that was chosen during a pause comes to its end
  protected get running() {
    return this.classList.contains('seen') && (this.classList.contains('still') || !this.classList.contains('paused'));
  }

  connectedCallback() {
    this.pause(calm);
    this.show(calm ? this.at : 0);
    this.buttons.forEach((button, i) => {
      button.onclick = () => this.show(i);
      button.onanimationend = () => this.show(i + 1); // the line over it is full
    });
    this.querySelector<HTMLElement>('.run')!.onclick = () => this.pause(!this.classList.contains('paused'));
    this.onkeydown = ({ key }) => {
      if (key !== 'ArrowLeft' && key !== 'ArrowRight') return;
      this.show(this.at + (key === 'ArrowRight' ? 1 : -1));
      this.buttons[this.at]!.focus();
    };
    let from: number | undefined;
    this.picture.addEventListener('pointerdown', (e) => (from = e.pointerType === 'touch' ? e.clientX : undefined));
    this.picture.addEventListener('pointercancel', () => (from = undefined)); // the page is being scrolled
    this.picture.addEventListener('pointerup', ({ clientX }) => {
      if (from !== undefined && Math.abs(clientX - from) > 40) this.show(this.at + (clientX < from ? 1 : -1));
      from = undefined;
    });
    new IntersectionObserver(
      ([at]) => {
        Steps.inView = Steps.inView.filter((e) => e !== this);
        if (at!.intersectionRatio >= 0.6) Steps.inView.push(this);
        Steps.turn();
      },
      { threshold: 0.6 },
    ).observe(this.picture);
  }

  private pause(on: boolean) {
    this.classList.toggle('paused', on);
    if (!on) this.classList.remove('still');
    const run = this.querySelector('.run')!;
    run.ariaLabel = (on ? this.dataset['play'] : this.dataset['pause'])!;
    run.querySelector('path')!.setAttribute('d', on ? 'M8 5v14l11-7z' : 'M6 5h4v14H6zM14 5h4v14h-4z');
  }

  private show(n: number) {
    const was = this.at;
    this.at = (n + this.buttons.length) % this.buttons.length;
    this.classList.toggle('still', this.classList.contains('paused'));
    for (const e of this.buttons) e.ariaPressed = 'false';
    void this.offsetWidth; // the line begins anew, also over the same button
    this.buttons[this.at]!.ariaPressed = 'true';
    this.changed(was);
  }
}
