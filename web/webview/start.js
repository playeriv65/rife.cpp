// In every frame of every page, before its own scripts: waits for a video that plays and only then asks the app for the engine (page.js), which is large
import { chosen } from '../dist/page.js';
import { app } from './app.js';
import { Film } from './native/film.js';

const OFTEN = 500; // ms

if (location.protocol === 'https:' && !app.told.start) {
  let wanted; // new frames; unknown until there is a video
  let round; // of the search for a video
  let film; // the videos of this page in the app's own player, where it has one
  const engine = () => {
    if (!app.content) return void app.ask('engine'); // runs page.js here, which sets app.content
    app.content.allow();
    void app.content.start();
  };
  // Only a video that the player cannot show gets its new frames in the page
  const begin = async () => {
    if (self !== top || !(await app.ask('film'))) return engine();
    film ??= new Film(app, { fails: engine, opens: () => app.content?.stop() });
  };
  const plays = () => !document.hidden && chosen(document)?.paused === false;
  // Not with setInterval: a page can end all timers, of which all scripts in it share the numbers
  const watch = async () => {
    const own = (round = {});
    do await scheduler.postTask(() => {}, { delay: OFTEN });
    while (own === round && !plays());
    if (own !== round) return;
    wanted ??= await app.ask('starts');
    if (wanted) void begin();
  };
  void watch();

  Object.assign(app.told, {
    start() {
      wanted = true;
      if (!film) void watch();
    },
    stop() {
      wanted = false;
      film?.stop();
      film = undefined;
      app.content?.stop();
    },
    film: (said) => film?.hear(said),
    // The app is no longer seen
    rest() {
      const video = chosen(document);
      if (!video?.paused) video?.pause();
      if (!film) return;
      // The player is gone with its memory; the next video that plays gets another one
      film.stop();
      film = undefined;
      void watch();
    },
  });

  // Whether the film on full screen is wide: then the phone is held sideways
  document.addEventListener(
    'fullscreenchange',
    () => {
      const full = document.fullscreenElement;
      const video = full && (full.matches('video') ? full : (full.querySelector('video') ?? chosen(document)));
      if (full) void app.ask('wide', !video?.videoWidth || video.videoWidth > video.videoHeight);
    },
    { capture: true },
  );
  void app.ask('here'); // so that the app can tell this frame something
}
