// Calls a function of tests/page.js in a browser and prints what it returns:
//   node tools/run.mjs FUNCTION [FOLDER] [JSON...]    the folder is /data for the page and the function's first argument
// The browser: RIFE_CHROME starts one without a window, with the flags of RIFE_CHROME_FLAGS (without them WebGPU runs on the processor); or RIFE_CHROME_PORT is the
// debugging port of one that runs already, also on another computer, which sees this one's port RIFE_WEB_PORT.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { Page } from './browser.mjs';
import { serve } from './serve.mjs';

const [name, folder, ...rest] = process.argv.slice(2);
const free = () => 20000 + Math.floor(Math.random() * 20000);
const web = Number(process.env.RIFE_WEB_PORT ?? free());
const server = await serve(web, resolve(folder ?? '.'));
let port = process.env.RIFE_CHROME_PORT;
let chrome;
let profile;
if (!port) {
  port = free();
  profile = mkdtempSync(join(tmpdir(), 'rife-chrome-'));
  const software = '--enable-unsafe-webgpu --enable-unsafe-swiftshader --use-webgpu-adapter=swiftshader --use-gl=angle --use-angle=swiftshader';
  const flags = (process.env.RIFE_CHROME_FLAGS ?? software).split(' ').filter(Boolean);
  chrome = spawn(
    process.env.RIFE_CHROME ?? 'google-chrome',
    [
      '--headless=new',
      '--no-sandbox',
      '--mute-audio',
      '--no-first-run',
      `--user-data-dir=${profile}`,
      `--remote-debugging-port=${port}`,
      ...flags,
      'about:blank',
    ],
    { stdio: process.env.RIFE_CHROME_LOG ? 'inherit' : 'ignore' },
  );
}
let code = 0;
try {
  const page = await Page.open(port, `http://localhost:${web}/empty`, { log: (...all) => console.error(...all) });
  const args = [...(folder ? ['/data'] : []), ...rest.map((r) => JSON.parse(r))];
  const made = await page.evaluate(`import('/tests/page.js').then((m) => m.${name}(...${JSON.stringify(args)}))`);
  console.log(JSON.stringify(made, null, 1));
  await page.close();
} catch (e) {
  console.error(e.message);
  code = 1;
}
if (chrome) {
  const gone = new Promise((done) => chrome.once('exit', done));
  chrome.kill();
  await gone;
  rmSync(profile, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 });
}
server.closeAllConnections();
server.close();
process.exitCode = code;
