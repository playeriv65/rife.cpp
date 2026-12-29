// In every page that opens as on a computer, before its own scripts. Most pages ask for the width of the window; on a phone they would then show their narrow layout, in which some sites have only a small video
const WIDE = 'width=1280'; // CSS pixels, where the wide layouts of the sites begin

if (window === top) {
  const all = () => document.querySelectorAll('meta[name="viewport" i]');
  const widen = () => {
    for (const asked of all()) if (asked.content !== WIDE) asked.content = WIDE;
  };
  new MutationObserver(widen).observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ['content'] });
  document.addEventListener('DOMContentLoaded', () => {
    if (all().length) return;
    const own = document.createElement('meta');
    own.name = 'viewport';
    own.content = WIDE;
    document.head.append(own);
  });
}
