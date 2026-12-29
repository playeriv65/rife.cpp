// A hole in the page where its video is: what the app shows below the page is seen there, and all that the page puts over its video stays above it
const FAR = 100000; // px, more than any page
const AWAY = `${FAR}px ${FAR}px`; // where the picture of the video goes: its element stays as it is, with the browser's own controls and the words of a <track>
const up = (e) => e.parentElement ?? e.getRootNode().host ?? null;
const clear = (color) => /^rgba\(.*, 0\)$|^transparent$/.test(color);

// Four rectangles around a place in an element, in the color that it has
export function around(color, { left, top, width, height }) {
  const px = (n) => `${Math.round(n * 100) / 100}px`;
  return {
    'background-color': 'transparent',
    'background-image': Array(4).fill(`linear-gradient(${color}, ${color})`).join(', '),
    'background-repeat': 'no-repeat',
    'background-attachment': 'scroll',
    'background-origin': 'border-box',
    'background-clip': 'border-box',
    'background-size': [`${2 * FAR}px ${FAR}px`, `${2 * FAR}px ${FAR}px`, `${FAR}px ${px(height)}`, `${FAR}px ${px(height)}`].join(', '),
    'background-position': [
      `${-FAR}px ${px(top - FAR)}`,
      `${-FAR}px ${px(top + height)}`,
      `${px(left - FAR)} ${px(top)}`,
      `${px(left + width)} ${px(top)}`,
    ].join(', '),
  };
}

// The picture of a video within its element
function pictureOf(video) {
  const { left, top, width, height } = video.getBoundingClientRect();
  if (/cover|fill/.test(getComputedStyle(video).objectFit)) return { left, top, width, height };
  const by = Math.min(width / video.videoWidth, height / video.videoHeight);
  const [w, h] = [by * video.videoWidth, by * video.videoHeight];
  return { left: left + (width - w) / 2, top: top + (height - h) / 2, width: w, height: h };
}

// Everything but a place in an element
function without({ left, top, width, height }) {
  const box = (l, t, r, b) => [[l, t], [r, t], [r, b], [l, b], [l, t]].map(([x, y]) => `${x}px ${y}px`); // prettier-ignore
  return `polygon(evenodd, ${[...box(-FAR, -FAR, FAR, FAR), ...box(left, top, left + width, top + height)].join(', ')})`;
}

const POINTS = Array.from({ length: 16 }, (_, i) => (i + 0.5) / 16); // of a side: where to look for what lies behind the video

const covers = (e) => {
  const { backgroundColor, opacity } = getComputedStyle(e);
  return opacity === '1' && (/^rgb\(/.test(backgroundColor) || e.matches('img, canvas'));
};

// What nobody sees behind a video, as something else covers it there, and the rest of what lies behind
function behind(video) {
  const { left, top, right, bottom, width, height } = video.getBoundingClientRect();
  const seen = new Set();
  const covered = new Set();
  const covering = new Map([[video, covers(video)]]);
  for (const x of POINTS)
    for (const y of POINTS) {
      const all = document.elementsFromPoint(left + x * width, top + y * height);
      let under = covering.get(video);
      for (const e of all.slice(all.indexOf(video) + 1 || all.length)) {
        (under ? covered : seen).add(e);
        if (!covering.has(e)) covering.set(e, covers(e));
        under ||= covering.get(e);
      }
    }
  for (const e of covered) {
    const box = e.getBoundingClientRect();
    const beside =
      Math.max(box.left, 0) < left || Math.max(box.top, 0) < top || Math.min(box.right, innerWidth) > right || Math.min(box.bottom, innerHeight) > bottom;
    if (beside || seen.has(e)) (covered.delete(e), seen.add(e));
  }
  return { seen, covered };
}

export class Hole {
  #before = []; // [element, property, value, priority]
  #video;
  #sheets = []; // [root, sheet]

  open(video) {
    this.close();
    this.#video = video;
    const place = pictureOf(video);
    const above = new Set();
    for (let e = up(video); e; e = up(e)) above.add(e);
    const { seen, covered } = behind(video);
    // Behind a hole the browser draws all that is there, and it has not much memory for that: a cut of each element inside of another one takes it all, and so does what nobody could see
    const outermost = (all) => {
      const others = new Set([...all].filter((e) => !above.has(e)));
      return [...others].filter((e) => !others.has(e.parentElement));
    };
    for (const e of outermost(covered)) this.#set(e, 'opacity', '0');
    for (const e of outermost(seen)) this.#set(e, 'clip-path', without(this.#within(e, place)));
    const root = document.documentElement;
    const { body } = document;
    const colors = new Map([video, ...above].map((e) => [e, getComputedStyle(e).backgroundColor]));
    const pictured = (e) => getComputedStyle(e).backgroundImage !== 'none';
    // The color of the page as a whole is that of <html>, or else of <body>, or else white
    const whole = [root, body].find((e) => e && (!clear(getComputedStyle(e).backgroundColor) || pictured(e)));
    for (const e of [video, ...above]) {
      if (e === root || e === whole) continue;
      if (clear(colors.get(e)) && !pictured(e)) continue;
      if (covered.has(e)) this.#set(e, 'background', 'none');
      else this.#cut(e, colors.get(e), place);
    }
    if (whole && whole !== root) this.#set(whole, 'background', 'none');
    const own = whole && colors.get(whole);
    if (covered.has(root)) this.#set(root, 'background', 'none');
    else this.#cut(root, document.fullscreenElement ? 'black' : !own || clear(own) ? 'Canvas' : own, place);
    this.#set(video, 'transition', 'none');
    this.#set(video, 'object-position', AWAY);
    this.#full(video);
  }

  // On full screen black lies behind the element that has it, and the rest of the page behind that
  #full(video) {
    let e = document.fullscreenElement;
    if (!e) return;
    for (let root = document; root; root = root.fullscreenElement?.shadowRoot) {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync('::backdrop { background: transparent !important }');
      root.adoptedStyleSheets.push(sheet);
      this.#sheets.push([root, sheet]);
    }
    for (; e && e !== document.documentElement; e = up(e)) {
      for (const other of e.parentNode.children)
        if (other !== e && !other.matches('head, rife-frames') && !other.contains(video)) this.#set(other, 'opacity', '0');
    }
  }

  // A place as the element counts it
  #within(e, place) {
    const box = e.getBoundingClientRect();
    const scale = e.offsetWidth ? box.width / e.offsetWidth : 1; // of a transform
    return { left: (place.left - box.left) / scale, top: (place.top - box.top) / scale, width: place.width / scale, height: place.height / scale };
  }

  #cut(e, color, place) {
    for (const [name, value] of Object.entries(around(color, this.#within(e, place)))) this.#set(e, name, value);
  }

  #set(e, name, value) {
    this.#before.push([e, name, e.style.getPropertyValue(name), e.style.getPropertyPriority(name)]);
    e.style.setProperty(name, value, 'important');
  }

  get video() {
    return this.#video;
  }

  // The page has written over it
  get lost() {
    return !!this.#video && this.#video.style.objectPosition !== AWAY;
  }

  close() {
    for (const [e, name, value, priority] of this.#before.reverse()) {
      if (value) e.style.setProperty(name, value, priority);
      else e.style.removeProperty(name);
    }
    for (const [root, sheet] of this.#sheets) root.adoptedStyleSheets = [...root.adoptedStyleSheets].filter((s) => s !== sheet);
    this.#before = [];
    this.#sheets = [];
    this.#video = undefined;
  }
}
