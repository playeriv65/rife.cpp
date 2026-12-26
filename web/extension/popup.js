// The popup of the toolbar's button. It asks the page what it does, twice a second, and tells it what to do; it keeps nothing itself, and opening it starts nothing
import { measured, wanted } from './engine/choice.js';
import { languageOf, line, manual, nameOf, presets, say } from './engine/words.js';
import { address, change, kept } from './settings.js';
import { look, send, stop } from './tab.js';

const $ = (selector) => document.querySelector(selector);
const put = (e, text) => e.textContent === text || (e.textContent = text);
const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
let page = {}; // what `look` said last
let settings = await kept();

const buttons = presets.map((preset) => {
  const button = document.createElement('button');
  button.append(document.createElement('span'), document.createElement('small'));
  button.onclick = () => act(() => change({ level: preset }));
  $('#presets').append(button);
  return button;
});

function draw() {
  const { on, now, area, elsewhere, closed, problem, late, lines = 1080, choice } = page;
  const { level = 'balanced', sites = {} } = settings;
  const language = languageOf(settings.language ?? navigator.language);
  const t = (name, values) => say(language, name, values);
  document.documentElement.lang = language;

  put($('#frames'), t('addFrames'));
  $('#on').ariaChecked = `${!!on}`;
  $('#on').disabled = !!closed;
  const host = elsewhere && (!on || now?.is === 'waiting') ? new URL(elsewhere.replace('*', '')).host : undefined;
  const text = () => {
    if (closed) return t('closed');
    if (host) return t('elsewhere', { host });
    if (on) return now ? line(now, language, 'level') : t('preparing');
    if (problem) return line({ is: problem }, language);
    if (area === 0) return t('none');
    return late > 0.08 ? t('late') : '';
  };
  put($('#line'), text());
  $('#state').hidden = !text();
  put($('#allow'), t('allow'));
  $('#allow').hidden = !host;

  buttons.forEach((button, i) => {
    const found = choice?.of[presets[i]] ?? wanted({ ...settings, level: presets[i] }, lines).replace('max-', '');
    put(button.children[0], nameOf(language, presets[i]));
    put(button.children[1], found.includes('/') ? nameOf(language, found) : '');
    button.ariaPressed = `${level === presets[i]}`;
  });
  put($('#manual'), manual(language, level) ?? '');
  $('#manual').hidden = !manual(language, level);
  $('#unmeasured').hidden = measured(settings);
  put($('#unmeasured span'), t('unmeasured'));
  put($('#unmeasured button'), t('measure'));

  const runs = on && now?.is === 'new';
  $('#time').hidden = !runs;
  if (runs) {
    put($('#time span'), t('perFrame'));
    put($('#ms'), t('ofMilliseconds', { ms: now.ms.toFixed(1), allowed: now.allowed.toFixed(1) }));
    $('#bar i').style.width = `${Math.min(100, (100 * now.ms) / now.allowed)}%`;
  }
  put($('#compared'), t('halves'));
  $('#halves button').ariaChecked = `${!!choice?.halves}`;
  $('#halves button').disabled = !runs && !choice?.halves;

  const own = tab?.url?.startsWith('https:') && !closed ? new URL(tab.url).hostname : undefined;
  $('#site').hidden = !own;
  put($('#itself span'), t('itself'));
  put($('#itself .soft'), own ?? '');
  $('#site button').ariaChecked = `${!!sites[own]}`;
  $('#settings').title = $('#settings').ariaLabel = t('settings');
}

async function refresh() {
  [page, settings] = await Promise.all([look(tab.id), kept()]);
  draw();
}
const act = async (what) => {
  await what();
  await refresh();
};
// The browser asks the user only if this is called at the very beginning of a click. background.js goes on from there, because the question may close this popup
async function request(origins, host) {
  void chrome.storage.session.set({ asked: { tab: tab.id, origins, host } });
  if (await chrome.permissions.request({ origins })) await chrome.runtime.sendMessage({ ask: 'answered' });
  else await chrome.storage.session.remove('asked');
  await refresh();
}

// Starting takes several steps, and the popup may be closed before the last one: background.js does them
$('#on').onclick = () => act(() => (page.on ? stop(tab.id) : chrome.runtime.sendMessage({ ask: 'start', of: tab.id })));
$('#allow').onclick = () => request([page.elsewhere]);
$('#halves button').onclick = () => act(() => send(tab.id, 'compare', !page.choice?.halves));
$('#site button').onclick = () => {
  const { hostname } = new URL(tab.url);
  const { [hostname]: there, ...others } = settings.sites ?? {};
  if (there) void act(() => change({ sites: others }));
  else void request([...new Set([address(tab.url), page.address, page.elsewhere].filter(Boolean))], hostname);
};
for (const button of [$('#settings'), $('#unmeasured button')])
  button.onclick = () => {
    void chrome.runtime.openOptionsPage();
    close();
  };

draw(); // at once, before the page has answered
document.body.classList.add('ready');
for (;;) {
  await refresh();
  await new Promise((done) => setTimeout(done, 500));
}
