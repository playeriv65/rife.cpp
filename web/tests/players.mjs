// Pages with players that many sites use, as their documentation arranges them. The players come from npm into a folder of your own (RIFE_PLAYERS) and are not part of this
// repository: video.js 8 and hls.js (Apache-2.0), DPlayer, ArtPlayer with artplayer-plugin-danmuku, Plyr and media-chrome (MIT)
const at = (path) => `/players/node_modules/${path}`;
const script = (path) => `<script src="${at(path)}"></script>`;
const style = (path) => `<link rel="stylesheet" href="${at(path)}">`;
const ours = 'magenta';
const words = `<track default kind="captions" srclang="en" src="words.vtt">`;
const box = '<div id="box" style="width:960px;height:540px"></div>';

export function players(html) {
  // The picture is ours, and over it are the player's own things: at the bottom its controls when the mouse has moved, in `over` its subtitles or bullet comments, in the
  // window and on full screen, entered as the player does it
  const player = (page, { over, full, ready }) => ({
    page,
    ready,
    see: [[480, 230, ours]],
    async then({ page, see, ball }) {
      const move = (x) => page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y: 300 });
      await move(300);
      await see([[10, 480, 'covered', 940, 58], ...(over ? [over] : [])], 3);
      if (!full) return;
      const { innerWidth: w, innerHeight: h } = await page.evaluate('({ innerWidth, innerHeight })');
      await page.evaluate(`void (${full})`);
      await see([[w - 100, h >> 1, ours]], 3);
      const [bottom] = await page.evaluate('[innerHeight]');
      await move(500);
      await see([[w - 100, bottom >> 1, ours], [10, bottom - 60, 'covered', w - 20, 58], ...(over ? [[0, 0, 'covered', w >> 1, bottom - 100]] : [])], 3);
      // The ball goes with the controls of the player
      await ball.state(['out', 'away']);
      await ball.shot('full');
      await ball.state('gone', 8);
    },
  });
  return {
    videojs: player(
      html(
        `<video id="p" class="video-js" width="960" height="540" controls muted loop autoplay><source src="film.webm" type="video/webm">${words}</video>${script('video.js/dist/video.min.js')}<script>const p = videojs('p')</script>`,
        style('video.js/dist/video-js.min.css'),
      ),
      { over: [100, 380, 'covered', 760, 110], full: 'p.requestFullscreen()' },
    ),
    dplayer: player(
      html(`${box}${script('dplayer/dist/DPlayer.min.js')}<script>const p = new DPlayer({ container: box, autoplay: true, loop: true, mutex: false, volume: 0, video: { url: 'film.webm' }, danmaku: { id: 'a', api: '/data/' } });
        p.video.muted = true; p.play(); setInterval(() => p.danmaku.draw({ text: 'A bullet comment that goes by', color: '#ffffff', type: 'right' }), 700)</script>`),
      { over: [0, 0, 'covered', 500, 150], full: `p.fullScreen.request('browser')` },
    ),
    artplayer: player(
      html(`${box}${script('artplayer/dist/artplayer.js')}${script('artplayer-plugin-danmuku/dist/artplayer-plugin-danmuku.js')}<script>
        const p = new Artplayer({ container: box, url: 'film.webm', muted: true, autoplay: true, loop: true, fullscreen: true,
          plugins: [artplayerPluginDanmuku({ danmuku: Array.from({ length: 40 }, (_, i) => ({ text: 'A bullet comment that goes by', time: i * 0.3, mode: 0, color: '#ffffff' })) })] })</script>`),
      { over: [0, 0, 'covered', 500, 150], full: 'p.fullscreen = true' },
    ),
    plyr: player(
      html(
        `<div style="width:960px"><video id="v" muted loop autoplay controls playsinline src="film.webm">${words}</video></div>${script('plyr/dist/plyr.min.js')}<script>const p = new Plyr('#v', { iconUrl: '${at('plyr/dist/plyr.svg')}', captions: { active: true, language: 'en' }, muted: true })</script>`,
        style('plyr/dist/plyr.css'),
      ),
      { over: [100, 380, 'covered', 760, 110], full: 'p.fullscreen.enter()' },
    ),
    media_chrome: player(
      html(
        `<media-controller id="p" style="width:960px;height:540px"><video slot="media" style="width:100%;height:100%" muted loop autoplay src="film.webm"></video><media-control-bar><media-play-button></media-play-button><media-time-range></media-time-range><media-fullscreen-button></media-fullscreen-button></media-control-bar></media-controller>${script('media-chrome/dist/iife/index.js')}`,
      ),
      { full: 'p.requestFullscreen()' },
    ),
    // Without a user interface of its own: the browser's controls
    hls: player(
      html(
        `<video id="v" style="width:960px;height:540px" muted loop controls></video>${script('hls.js/dist/hls.min.js')}<script>const h = new Hls(); h.loadSource('film.m3u8'); h.attachMedia(v); h.on(Hls.Events.MANIFEST_PARSED, () => v.play())</script>`,
      ),
      { full: 'v.requestFullscreen()', ready: 'v.currentTime > 0' },
    ),
  };
}
