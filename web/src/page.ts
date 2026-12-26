// Videos of other people's pages: which one is meant, whether it can be read, and where a picture over it belongs

// The components of a page can only be found by looking at all of its elements. On a large page that takes a while, so it is done for 1% of the time at most
const SHARE = 100;
const OFTEN = 500; // ms
let components: ShadowRoot[] = [];
let next = 0;
function look(): void {
  const start = performance.now();
  if (start < next) return;
  components = [];
  const into = (root: Document | ShadowRoot): void => {
    for (const { shadowRoot } of root.querySelectorAll('*')) if (shadowRoot) (components.push(shadowRoot), into(shadowRoot));
  };
  into(document);
  const end = performance.now();
  next = end + Math.max(OFTEN, SHARE * (end - start)) - OFTEN / 10;
}
// All of them, also inside of the components of the page
function videos(root: Document): HTMLVideoElement[] {
  look();
  return [root, ...components].flatMap((r) => [...r.querySelectorAll('video')]);
}

// CSS pixels of an element that are inside of the window
export function visibleArea(element: Element): number {
  const { left, right, top, bottom } = element.getBoundingClientRect();
  const [w, h] = [Math.min(right, innerWidth) - Math.max(left, 0), Math.min(bottom, innerHeight) - Math.max(top, 0)];
  return w > 0 && h > 0 && element.checkVisibility({ opacityProperty: true, visibilityProperty: true }) ? w * h : 0;
}

// The video that people look at: the largest one with a picture, of which a paused one counts a quarter. The present one stays until another is clearly the one, so that a
// page that scrolls does not go back and forth
export function chosen(root: Document, present?: HTMLVideoElement): HTMLVideoElement | undefined {
  const worth = (v: HTMLVideoElement) => (v.videoWidth && !v.matches(':picture-in-picture') ? visibleArea(v) * (v.paused ? 0.25 : 1) : 0);
  let best: HTMLVideoElement | undefined;
  let most = present?.isConnected && present.ownerDocument === root ? 1.5 * worth(present) : 0;
  if (most) best = present;
  for (const v of videos(root)) if (worth(v) > most) [best, most] = [v, worth(v)];
  return best;
}

// Why the pixels of a video cannot be read, if so. Protected videos stay as they are
export function readable(video: HTMLVideoElement): 'protected' | 'unreadable' | undefined {
  if (video.mediaKeys) return 'protected';
  const probe = new OffscreenCanvas(1, 1).getContext('2d')!;
  try {
    probe.drawImage(video, 0, 0, 1, 1);
    probe.getImageData(0, 0, 1, 1);
  } catch {
    return 'unreadable';
  }
  return undefined;
}

// In front of which element something that lies over the video belongs, so that all that the page itself puts over the video stays above. It is positioned, with the z-index of
// the video. Behind a positioned video that is the next place in the order of drawing. A video that is not positioned is drawn before everything that is, also before
// controls that stand in front of it in the document: then the place is in front of those
export function place(video: HTMLElement): { parent: Node; before: Node | null } {
  let found: { parent: Node; before: Node | null } = { parent: video.parentNode!, before: video.nextSibling };
  const box = video.getBoundingClientRect();
  for (let e: Element | null = video; e && !layered(e); e = e.parentElement) {
    for (let s = e.previousElementSibling; s; s = s.previousElementSibling) {
      const b = s.getBoundingClientRect();
      const over = b.width > 0 && b.left < box.right && b.right > box.left && b.top < box.bottom && b.bottom > box.top;
      if (over && layered(s)) found = { parent: s.parentNode!, before: s };
    }
    const { parentElement } = e;
    if (!parentElement || /auto|scroll/.test(getComputedStyle(parentElement).overflow)) break; // it would not scroll with the video
  }
  return found;
}

const inFlex = (e: Element) => !!e.parentElement && /flex|grid/.test(getComputedStyle(e.parentElement).display);

// The z-index that counts for an element: without a position only those in a flex box or a grid have one
export function depth(e: Element): string {
  const { position, zIndex } = getComputedStyle(e);
  return position !== 'static' || inFlex(e) ? zIndex : 'auto';
}

// Drawn in the order of z-index, not with the text
function layered(e: Element): boolean {
  const { position, transform, opacity, filter, isolation, willChange } = getComputedStyle(e);
  return (
    position !== 'static' ||
    transform !== 'none' ||
    opacity !== '1' ||
    filter !== 'none' ||
    isolation === 'isolate' ||
    /transform|opacity/.test(willChange) ||
    depth(e) !== 'auto'
  );
}
