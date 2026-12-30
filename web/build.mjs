// Builds dist/: the kernels of src/engine/shaders as WGSL, the plan of the network (src/engine/webgpu) as WebAssembly, and the TypeScript of src/.
// Needs in the environment or in ../.env: RIFE_SLANGC (Slang, the version of cmake/shaders.cmake), RIFE_VULKAN_HEADERS (its include directory), RIFE_EMCC (em++).
import { execFile, execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { availableParallelism } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';

const web = import.meta.dirname;
const root = join(web, '..');
const shaders = join(root, 'src/engine/shaders');
const dist = join(web, 'dist');
if (existsSync(join(root, '.env'))) process.loadEnvFile(join(root, '.env'));
const tool = (name) => process.env[name] ?? `${name} is not set`;
const run = promisify(execFile);

// The kernels that the plan can ask for: those without matrix units, for 8 bits per sample
const WANTED =
  /^(input_(area_)?n\d|average_\w+|reduce_\w+|pyramid_\w+|coefficients_\d|correct|cells|motion|keep|output|plain_[a-z_]+|enc0_conv_\w+|b4_(head|stem)_conv_\w+|enc0|enc3\w*|enc_conv_8|b4_(head|stem|last\w*|conv1_\d+|res_8))$/;

// Those that read the pictures into a network that sees RGB, a file of their own: few models do
const RGB = /^rgb_(?!encoder)/;

const IN_BUFFER = /^(correct|plain_.*)$/;

const RATES = /^probe_(read|write|copy|mad16_256|mad32_256)$/; // for src/device.ts

function kinds(wgsl) {
  const found = {};
  for (const [, at, space, type] of wgsl.matchAll(/@binding\((\d+)\) @group\(0\) var(?:<([^>]+)>)? \w+ : ([^;]+);/g))
    found[at] = space?.replace('storage, ', '') ?? type;
  return found;
}

// Slang makes a variable of every value. Safari refuses a function whose variables have more than 8 KB together, so what never changes is written as a value
const changed = (wgsl, name) => new RegExp(`^[ (]*${name}\\b[^=;]*=(?!=)|&\\(*${name}\\b`, 'm').test(wgsl);

// Slang writes a sum of many products as one expression, a bracket in a bracket for every product, and Chrome's parser stops at 128: the inner ones get names
const DEEPEST = 24;
function named(line, number) {
  const before = [];
  const open = [{ text: '', deep: 0, plain: false }];
  for (const c of line) {
    const [now] = open;
    if ('(['.includes(c)) open.unshift({ text: c, deep: 0, plain: c === '(' && !/[\w>)\]]$/.test(now.text) });
    else if (')]'.includes(c)) {
      const { text, deep, plain } = open.shift();
      const [now] = open;
      const call = /\bfma$/.test(now.text) ? 'fma' : '';
      const whole = (plain || call) && deep >= DEEPEST;
      const name = `sum_${number}_${before.length}`;
      if (whole) before.push(`let ${name} = ${call}${text}${c};\n`);
      now.text = whole ? now.text.slice(0, now.text.length - call.length) + name : now.text + text + c;
      now.deep = Math.max(now.deep, whole ? 0 : deep + 1);
    } else now.text += c;
  }
  return before.join('') + open[0].text;
}
const shallow = (wgsl) =>
  wgsl
    .split('\n')
    .map((line, i) => (/^[^@{}]*;$/.test(line) ? named(line, i) : line))
    .join('\n');

async function kernel(name, file, defines) {
  const { stdout } = await run(
    tool('RIFE_SLANGC'),
    [
      ['', 'measure', 'opponents'].map((folder) => join(shaders, folder, `${file}.slang`)).find(existsSync),
      '-target',
      'wgsl',
      '-entry',
      'main',
      '-stage',
      'compute',
      '-I',
      shaders,
      '-Wno-41012',
      ...[...defines, 'WEB'].map((d) => `-D${d}`),
    ],
    { maxBuffer: 1 << 26 },
  );
  const sizes = new Set();
  // Asking a texture for its size is an instruction of its own for every sample, and WebGPU's samplers want coordinates from 0 to 1. The host knows the sizes
  const textures = new Set();
  const binding = Object.fromEntries([...stdout.matchAll(/@binding\((\d+)\) @group\(0\) var (\w+) : texture_2d/g)].map((m) => [m[2], m[1]]));
  const code = stdout
    .replace(/textureDimensions\(\((\w+)\)\)/g, (_, texture) => {
      if (!(texture in binding)) throw new Error(`${name}: a function that gets a texture is not inlined`);
      textures.add(binding[texture]);
      return `vec2<u32>(WIDTH_${binding[texture]}, HEIGHT_${binding[texture]})`;
    })
    .replace(/(?:i32\()?\b77000(\d)\b\)?/g, (_, id) => (sizes.add(id), `SIZE_${id}`)) // GROUP_CONSTANT in common.slang
    .replace(
      /var (\w+) : u32;\s+var (\w+) : u32;\s+\{var dim = vec2<u32>\((\w+), (\w+)\);\(\(\1\)\) = dim.x;\(\(\2\)\) = dim.y;\};/g,
      'let $1 : u32 = $3;\nlet $2 : u32 = $4;',
    )
    .replace(/\};$/gm, '}') // Safari up to 27.2 takes no empty statement in the body of a loop
    .replace(/\n\s*\n/g, '\n')
    .replace(/^ +/gm, '')
    .replace(/^var (\w+)( : (?:\w+|vec\d<\w+>) = )/gm, (all, name, rest) => (changed(stdout, name) ? all : `let ${name}${rest}`));
  const constants = [...sizes].map((id) => `@id(${id}) override SIZE_${id} : i32;\n`);
  for (const b of textures) constants.push(`override WIDTH_${b} : u32;\noverride HEIGHT_${b} : u32;\n`);
  const wgsl = shallow(code).replace(/^(enable [^\n]*\n)?/, (first) => first + constants.join(''));
  return [
    name,
    { wgsl, constants: [...wgsl.matchAll(/@id\((\d+)\) override/g)].map((m) => Number(m[1])), textures: [...textures].map(Number), bindings: kinds(wgsl) },
  ];
}

async function kernels(list, wanted, to) {
  const lines = readFileSync(join(shaders, list), 'utf8')
    .split('\n')
    .map((l) => l.replace(/#.*/, '').trim().split(/\s+/))
    .filter(([name, file]) => file && wanted.test(name) && !/_(pointers|texels)$/.test(name))
    // What a group shares in a buffer (common.slang): the plan asks for that form or the other
    .flatMap((line) => (IN_BUFFER.test(line[0]) ? [line, [`${line[0]}_in_buffer`, line[1], ...line.slice(2), 'IN_BUFFER']] : [line]))
    .flatMap(([name, file, ...defines]) => [
      [name, file, defines],
      [`${name}_fp32_only`, file, [...defines, 'NO_FP16']],
    ]);
  const made = [];
  const next = async () => {
    while (lines.length) made.push(await kernel(...lines.shift()));
  };
  await Promise.all(Array.from({ length: Math.min(8, availableParallelism()) }, next));
  made.sort();
  writeFileSync(join(dist, to), `const all = ${JSON.stringify(Object.fromEntries(made))};\nexport const kernels = async () => all;\n`);
}

function plan() {
  const engine = join(root, 'src/engine');
  const sources = ['webgpu/plan.cpp', 'vulkan/network.cpp', 'vulkan/weights.cpp', 'vulkan/opponents.cpp', '../core/model.cpp', '../core/compare.cpp'].map((f) =>
    join(engine, f),
  );
  execFileSync(
    tool('RIFE_EMCC'),
    [
      ...sources,
      '-std=c++17',
      '-Oz',
      '-flto',
      '-fwasm-exceptions',
      '-DVK_USE_64_BIT_PTR_DEFINES=1',
      '-DRIFE_OPPONENTS',
      '-Wno-int-to-pointer-cast',
      `-I${join(root, 'include')}`,
      `-I${tool('RIFE_VULKAN_HEADERS')}`,
      '--no-entry',
      '-sSTANDALONE_WASM',
      '-sALLOW_MEMORY_GROWTH',
      '-sERROR_ON_UNDEFINED_SYMBOLS=0',
      '-sMALLOC=emmalloc',
      '-sWASM_LEGACY_EXCEPTIONS=0',
      '-o',
      join(dist, 'plan.wasm'),
    ],
    { stdio: 'inherit' },
  );
}

// What the extension says in pages with the words of RIFE Kit (src/words.ts)
const TEXTS = [
  ...['smoothPreset', 'balanced', 'quality', 'byHand', 'levelLines', 'levelAll', 'fourBlocks', 'fiveBlocks', 'rateChange', 'tooSlow', 'preparing', 'compiling'],
  ...['enough', 'notSmooth', 'errorNotReadable', 'errorNoWebGpu', 'settings', 'ofMilliseconds', 'measure'],
  ...[
    'framesPerSecond',
    'perNewFrame',
    'newFrames',
    'perSecond',
    'level',
    'missedFrames',
    'video',
    'milliseconds',
    'lateBecause',
    'behindFilm',
    'ownThread',
    'pageThread',
  ],
  'sendReport',
];
function labels() {
  const of = (language) => {
    const all = JSON.parse(readFileSync(join(root, `app/lib/l10n/intl_${language}.arb`), 'utf8'));
    const missing = TEXTS.find((name) => !all[name]);
    if (missing) throw new Error(`app/lib/l10n has no ${missing}`);
    return TEXTS.map((name) => [name, all[name]]);
  };
  const both = Object.fromEntries(['en', 'zh'].map((language) => [language, Object.fromEntries(of(language))]));
  const icon = readFileSync(join(root, 'app/icon/icon.svg'), 'utf8').trim();
  writeFileSync(join(dist, 'labels.js'), `export const labels = ${JSON.stringify(both)};\nexport const icon = ${JSON.stringify(icon)};\n`);
}

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist);
// A library of others, as they publish it: license and source in NOTICE
copyFileSync(join(web, 'node_modules/mediabunny/dist/bundles/mediabunny.min.mjs'), join(dist, 'mediabunny.js'));
copyFileSync(join(web, 'node_modules/mediabunny/LICENSE'), join(dist, 'mediabunny-LICENSE.txt'));
labels();
await Promise.all([
  kernels('kernels.txt', WANTED, 'kernels.js'),
  kernels('kernels.txt', RGB, 'rgb.js'),
  kernels('measure/kernels.txt', RATES, 'rates.js'),
  kernels('opponents/kernels.txt', /./, 'opponents.js'),
  Promise.resolve().then(plan),
]);
execFileSync(process.execPath, [join(web, 'node_modules/typescript/bin/tsc'), '-p', web], { stdio: 'inherit' });
