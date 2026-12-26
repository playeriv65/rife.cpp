// In all pages, if the user wants the ball on every one with a video (background.js registers it then): only this, until there is a video that is large enough
{
  const EVENTS = ['loadeddata', 'playing', 'resize']; // of a <video>; `document` hears them on their way down
  const videos = function* (root) {
    yield* root.querySelectorAll('video');
    for (const { shadowRoot } of root.querySelectorAll('*')) if (shadowRoot) yield* videos(shadowRoot);
  };
  const large = (v) => v.videoWidth > 0 && v.clientWidth >= 200 && v.clientHeight >= 150;
  const found = () => {
    for (const event of EVENTS) document.removeEventListener(event, heard, true);
    removeEventListener('click', clicked, true);
    if (self === top) void import(chrome.runtime.getURL('content.js')).then((content) => content.show());
    else void chrome.runtime.sendMessage({ ask: 'show' });
  };
  const heard = ({ target }) => target.localName === 'video' && large(target) && found();
  // The components of a page keep the events of their videos to themselves: so a look into them at first, and after clicks
  let waits = false;
  const look = () => {
    waits = false;
    for (const v of videos(document)) if (large(v)) return found();
  };
  const clicked = () => {
    if (waits) return;
    waits = true;
    setTimeout(() => requestIdleCallback(look), 1500);
  };
  for (const event of EVENTS) document.addEventListener(event, heard, true);
  addEventListener('click', clicked, true);
  requestIdleCallback(look);
}
