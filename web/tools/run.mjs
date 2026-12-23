// Calls a function of tests/page.js in a browser and prints what it returns:
//   node tools/run.mjs FUNCTION [FOLDER] [JSON...]    the folder is /data for the page and the function's first argument
// The browser: RIFE_CHROME starts one without a window, with the flags of RIFE_CHROME_FLAGS (without them WebGPU runs on the processor); or RIFE_CHROME_PORT is the
// debugging port of one that runs already, also on another computer, which sees this one's port RIFE_WEB_PORT.
import { mkdirSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { free, Page, start } from './browser.mjs';
import { serve } from './serve.mjs';

const [name, folder, ...rest] = process.argv.slice(2);
const web = Number(process.env.RIFE_WEB_PORT ?? free());
const server = await serve(web, resolve(folder ?? '.'));
const chrome = process.env.RIFE_CHROME_PORT ? undefined : await start();
const port = process.env.RIFE_CHROME_PORT ?? chrome.port;
let code = 0;
try {
  // The page asks for a picture of itself by writing `screenshot NAME` to the console: FOLDER/out/NAME.png
  const log = async (...all) => {
    const name = /^screenshot (\w+)$/.exec(all[0])?.[1];
    if (!name) return console.error(...all);
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    mkdirSync(join(folder, 'out'), { recursive: true });
    writeFileSync(join(folder, 'out', `${name}.png`), Buffer.from(data, 'base64'));
  };
  const page = await Page.open(port, `http://localhost:${web}/empty`, { log });
  const args = [...(folder ? ['/data'] : []), ...rest.map((r) => JSON.parse(r))];
  const made = await page.evaluate(`import('/tests/page.js').then((m) => m.${name}(...${JSON.stringify(args)}))`);
  console.log(JSON.stringify(made, null, 1));
  await page.close();
} catch (e) {
  console.error(e.message);
  code = 1;
}
await chrome?.stop();
server.closeAllConnections();
server.close();
process.exitCode = code;
