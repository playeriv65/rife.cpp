{{flutter_js}}
{{flutter_build_config}}

// Everything comes from this site, the fonts too (tool/build_web.sh)
const here = new URL('.', document.baseURI).href;
if (new URLSearchParams(location.search).has('log')) import(`${here}engine/log.js`); // web/src/log.ts
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: `${here}canvaskit/`,
    fontFallbackBaseUrl: `${here}fonts/`,
    suppressMultithreadingWarning: true, // one thread draws this fast enough, and any host will do
  },
});
