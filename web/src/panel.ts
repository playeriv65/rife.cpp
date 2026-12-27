// The panel of the extension: the switch, what is seen now, the presets, the time per new frame, the site. The popup of the toolbar's button (extension/popup.js) shows
// it. It keeps nothing: `draw` gets what the page and the settings say, and `act` tells background.js what to do
import { measured, wanted, type Choice, type Kept } from './choice.js';
import { icon } from './labels.js';
import { languageOf, line, manual, nameOf, presets, say, type Now } from './words.js';

// What `look` of extension/tab.js says of a page
export interface Page {
  on?: boolean;
  now?: Now;
  choice?: Choice;
  problem?: 'protected' | 'unreadable'; // of a video without new frames
  lines?: number; // of the video
  area?: number; // that is seen of it; 0: there is none
  late?: number; // s that the sound is behind for good
  address?: string; // of the frame with the video
  elsewhere?: string; // the address of a larger frame that the extension may not enter
  closed?: boolean; // no extension may be here
  top?: { host?: string; address: string }; // host: only where new frames could start by themselves
}
export type Act = (name: string, value?: unknown) => unknown;

export const sheet = new CSSStyleSheet();
sheet.replaceSync(`
  .panel { --surface: #ffffff; --card: #f3f3f3; --text: #1a1a1a; --soft: #5c5c5c; --edge: #d6d6d6; --accent: #1d62dc; --on: #fff; --chosen: #dce8fc; --warn: #b25e00; }
  @media (prefers-color-scheme: dark) {
    .panel { --surface: #0e0e0e; --card: #1a1a1a; --text: #f0f0f0; --soft: #ababab; --edge: #363636; --accent: #7dabff; --on: #05204f; --chosen: #1c2f52; --warn: #ffb95c; }
    /* the icon of the program on a dark ground */
    header path:first-child { fill: #a9b6bf; }
    header path:last-child { fill: #4b8bff; }
  }
  * { box-sizing: border-box; }
  [hidden] { display: none !important; }
  .panel { background: var(--surface); color: var(--text); text-align: start; font: 14px/20px Roboto, system-ui, 'Microsoft YaHei UI', 'PingFang SC', sans-serif; font-variant-numeric: tabular-nums; }
  button { font: inherit; color: inherit; background: none; border: 0; margin: 0; padding: 0; border-radius: 8px; cursor: pointer; }
  button:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
  button:disabled { cursor: default; opacity: 0.4; }
  header { display: flex; align-items: center; gap: 8px; height: 44px; padding: 0 8px 0 16px; border-bottom: 1px solid var(--edge); font-weight: 600; }
  header svg { width: 20px; height: 20px; }
  #settings { margin-left: auto; width: 32px; height: 32px; display: grid; place-items: center; color: var(--soft); }
  #settings svg { width: 18px; height: 18px; }
  #settings:hover, .text:hover { background: var(--card); }
  main { display: grid; gap: 14px; padding: 14px 16px 16px; }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
  .big { font-size: 18px; line-height: 28px; font-weight: 500; }
  .soft { color: var(--soft); font-size: 13px; }
  .soft p { margin: 4px 0 0; overflow-wrap: anywhere; }
  .text { flex: none; padding: 4px 12px; color: var(--accent); border: 1px solid var(--edge); font-weight: 500; }
  [role='switch'] { flex: none; position: relative; width: 36px; height: 20px; border: 2px solid var(--soft); border-radius: 13px; }
  [role='switch']::after { content: ''; position: absolute; top: 3px; left: 3px; width: 10px; height: 10px; border-radius: 50%; background: var(--soft); transition: left 0.1s; }
  [role='switch'][aria-checked='true'] { background: var(--accent); border-color: var(--accent); }
  [role='switch'][aria-checked='true']::after { left: 19px; background: var(--on); }
  .big [role='switch'] { width: 48px; height: 26px; }
  .big [role='switch']::after { top: 4px; left: 4px; width: 14px; height: 14px; }
  .big [role='switch'][aria-checked='true']::after { left: 26px; }
  #presets { display: grid; grid-template-columns: repeat(3, 1fr); overflow: hidden; border: 1px solid var(--edge); border-radius: 8px; }
  #presets button { padding: 7px 2px; border-radius: 0; }
  #presets button + button { border-left: 1px solid var(--edge); }
  #presets button:hover { background: var(--card); }
  #presets button:focus-visible { outline-offset: -2px; }
  #presets button[aria-pressed='true'] { background: var(--chosen); color: var(--text); font-weight: 600; }
  #presets small { display: block; text-wrap: balance; font-size: 11px; line-height: 15px; font-weight: 400; color: var(--soft); }
  #report { display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 36px; padding: 0 16px; background: var(--chosen); font-weight: 500; }
  #report svg { flex: none; width: 18px; height: 18px; }
  #report:hover { box-shadow: inset 0 0 0 1px var(--accent); }
  #bar { height: 4px; margin-top: 6px; overflow: hidden; border-radius: 2px; background: var(--edge); }
  #bar i { display: block; height: 100%; background: var(--accent); }
  @media (prefers-reduced-motion) { * { transition: none !important; } }
`);

const HTML = `
  <header>${icon}RIFE
    <button id="settings"><svg viewBox="0 0 18 18" fill="none" stroke="currentColor"><circle cx="9" cy="9" r="4.6" stroke-width="2.2" /><circle cx="9" cy="9" r="7.2" stroke-width="2.6" stroke-dasharray="2.83 2.83" /></svg></button>
  </header>
  <main>
    <div>
      <div class="row big"><label id="frames"></label><button id="on" role="switch" aria-labelledby="frames"></button></div>
      <div class="row soft" id="state"><p id="line" aria-live="polite"></p><button class="text" id="allow"></button></div>
    </div>
    <div class="soft"><div id="presets"></div><p id="manual"></p></div>
    <div class="row soft" id="unmeasured"><span></span><button class="text" id="measure"></button></div>
    <div class="soft" id="time"><div class="row"><span></span><span id="ms"></span></div><div id="bar"><i></i></div></div>
    <div class="row"><label id="watches"></label><button id="monitor" role="switch" aria-labelledby="watches"></button></div>
    <div class="row" id="own"><label id="itself"><span></span><br /><span class="soft"></span></label><button id="site" role="switch" aria-labelledby="itself"></button></div>
    <button id="report"><svg viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"><rect x="2" y="3.5" width="14" height="11" rx="1.5" /><path d="m2.5 5 6.5 5 6.5-5" /></svg><span></span></button>
  </main>`;

const put = (e: Element, text: string) => e.textContent === text || (e.textContent = text);

export class Panel {
  readonly element = Object.assign(document.createElement('div'), { className: 'panel', innerHTML: HTML });
  private readonly buttons = presets.map((preset) => {
    const button = document.createElement('button');
    button.append(document.createElement('span'), document.createElement('small'));
    button.onclick = () => this.act('level', preset);
    return button;
  });
  private page: Page = {};
  private kept: Kept = {};

  // reports: they have somewhere to go
  constructor(
    private readonly act: Act,
    reports = false,
  ) {
    const { $ } = this;
    $('#presets').append(...this.buttons);
    $('#report').hidden = !reports;
    $('#report').onclick = () => act('report');
    $('#on').onclick = () => act(this.page.on ? 'stop' : 'start');
    $('#allow').onclick = () => act('allow', [this.page.elsewhere]);
    $('#site').onclick = () => {
      const { top, address, elsewhere } = this.page;
      const { host } = top!;
      if (this.kept.sites?.[host!]) act('site', { host });
      else act('site', { host, origins: [...new Set([top!.address, address, elsewhere].filter(Boolean))] });
    };
    $('#monitor').onclick = (e) => act('monitor', (e.currentTarget as HTMLElement).ariaChecked !== 'true');
    for (const name of ['#settings', '#measure']) $(name).onclick = () => act('settings');
  }
  private readonly $ = (selector: string) => this.element.querySelector<HTMLButtonElement>(selector)!;

  draw(page: Page, kept: Kept): void {
    [this.page, this.kept] = [page, kept];
    const { $ } = this;
    const { on, now, area, elsewhere, closed, problem, late = 0, lines = 1080, choice, top } = page;
    const { level = 'balanced', sites = {} } = kept;
    const language = languageOf(kept.language ?? navigator.language);
    const t = (name: string, values?: Record<string, string>) => say(language, name, values);
    this.element.lang = language;

    put($('#frames'), t('addFrames'));
    $('#on').ariaChecked = `${!!on}`;
    $('#on').disabled = !!closed;
    const host = elsewhere && (!on || now?.is === 'waiting') ? new URL(elsewhere.replace('*', '')).host : undefined;
    const text = () => {
      if (closed) return t('closed');
      if (host) return t('elsewhere', { host });
      if (on) return now ? line(now, language) : '';
      if (problem) return line({ is: problem }, language);
      if (area === 0) return t('none');
      return late > 0.08 ? t('late') : '';
    };
    put($('#line'), text());
    $('#state').hidden = !text();
    put($('#allow'), t('allow'));
    $('#allow').hidden = !host;

    this.buttons.forEach((button, i) => {
      const found = choice?.of[presets[i]] ?? wanted({ ...kept, level: presets[i] }, lines).replace('max-', '');
      put(button.children[0], nameOf(language, presets[i]));
      put(button.children[1], found.includes('/') ? nameOf(language, found) : '');
      button.ariaPressed = `${level === presets[i]}`;
    });
    put($('#manual'), manual(language, level) ?? '');
    $('#manual').hidden = !manual(language, level);
    $('#unmeasured').hidden = measured(kept);
    put($('#unmeasured span'), t('unmeasured'));
    put($('#measure'), t('measure'));

    const runs = on && now?.is === 'new' ? now : undefined;
    $('#time').hidden = !runs;
    if (runs) {
      put($('#time span'), t('perNewFrame'));
      put($('#ms'), t('ofMilliseconds', { ms: runs.ms.toFixed(1), allowed: runs.allowed.toFixed(1) }));
      $('#bar i').style.width = `${Math.min(100, (100 * runs.ms) / runs.allowed)}%`;
    }

    put($('#watches'), t('monitor'));
    $('#monitor').ariaChecked = `${!!kept.monitor}`;
    $('#own').hidden = !top?.host;
    put($('#itself span'), t('itself'));
    put($('#itself .soft'), top?.host ?? '');
    $('#site').ariaChecked = `${!!sites[top?.host ?? '']}`;
    put($('#report span'), t('sendReport'));
    $('#settings').ariaLabel = t('settings');
  }
}
