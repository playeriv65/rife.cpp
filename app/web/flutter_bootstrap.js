{{flutter_js}}
{{flutter_build_config}}

// Everything comes from this site, the fonts too (tool/build_web.sh)
const here = new URL('.', document.baseURI).href;
import(`${here}engine/log.js`).catch(console.error); // web/src/log.ts, before the engine
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: `${here}canvaskit/`,
    fontFallbackBaseUrl: `${here}fonts/`,
    suppressMultithreadingWarning: true, // one thread draws this fast enough, and any host will do
  },
});
