import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pipeline } from '../dist/gpu.js';

const lists = await Promise.all(['kernels', 'rgb', 'rates', 'opponents'].map(async (file) => (await import(`../dist/${file}.js`)).kernels()));

test('no kernel has what Safari refuses though WGSL has it: an empty statement', () => {
  for (const kernels of lists) for (const [name, { wgsl }] of Object.entries(kernels)) assert.doesNotMatch(wgsl, /[;{}]\s*;/, name);
});

// An Adreno 750 reaches 0.41 TFLOPS with it and 1.74 with 32 bits: its fused operation has 32 bits, so every value is converted there and back
test('no kernel asks for the fused multiply-add of 16-bit values', () => {
  for (const kernels of lists)
    for (const [name, { wgsl }] of Object.entries(kernels)) if (wgsl.includes('enable f16')) assert.doesNotMatch(wgsl, /\bfma\(/, name);
});

// The largest sizes that WebKit takes: GlobalVariableRewriter.cpp in Source/WebGPU/WGSL
test('the variables of a function have less than 8 KB', () => {
  const bytes = (type) => {
    const [, length, of] = /^vec(\d)<(\w+)>$/.exec(type) ?? [, 1, type];
    if (/^[fiu](16|32)$|^bool$/.test(of)) return (length === '3' ? 4 : Number(length)) * (of === 'f16' ? 2 : 4);
    const [, item, count] = /^array<(.*), \(?i32\((\d+)\)\)?>$/.exec(type) ?? [];
    return item ? bytes(item) * Number(count) : 64; // a structure
  };
  for (const kernels of lists)
    for (const [name, { wgsl }] of Object.entries(kernels))
      for (const body of wgsl.split(/^fn /m)) {
        const sum = [...body.matchAll(/^var (?!<)\w+ : ([^=;]+?)(?: =.*)?;$/gm)].reduce((n, [, type]) => n + bytes(type), 0);
        assert(sum < 8192, `${name}: ${sum}`);
      }
});

// Chrome's parser stops at 128
test('no expression has more than 64 brackets in each other', () => {
  for (const kernels of lists)
    for (const [name, { wgsl }] of Object.entries(kernels)) {
      let [depth, most] = [0, 0];
      for (const c of wgsl)
        if ('(['.includes(c)) most = Math.max(most, ++depth);
        else if (')]'.includes(c)) --depth;
      assert(most <= 64, `${name}: ${most}`);
    }
});

test('the form of a kernel without 16-bit arithmetic can take the place of the other', () => {
  for (const kernels of lists)
    for (const [name, { bindings, constants, textures }] of Object.entries(kernels)) {
      const plain = kernels[`${name}_fp32_only`];
      if (plain) assert.deepEqual({ bindings, constants, textures }, { bindings: plain.bindings, constants: plain.constants, textures: plain.textures }, name);
    }
});

test('a pipeline that fails says which, why, and what the compiler has said', async (t) => {
  t.mock.method(console, 'warn', () => {});
  const device = {
    pushErrorScope() {},
    popErrorScope: async () => null,
    createShaderModule: () => ({ getCompilationInfo: async () => ({ messages: [{ lineNum: 78, linePos: 73, message: 'Not a valid statement' }] }) }),
    createComputePipelineAsync: () => Promise.reject(Object.assign(new Error(''), { name: 'GPUPipelineError', reason: 'validation' })),
  };
  await assert.rejects(pipeline(device, 'cells 64x36', '', { layout: 'auto' }), {
    name: 'GPUPipelineError',
    message: 'cells 64x36 (validation): line 78:73: Not a valid statement',
  });
});

test('a video wider than the default texture limit can use the full width of the adapter', async () => {
  const { needs } = await import('../dist/rife.js');
  const adapter = { features: new Set(['texture-formats-tier1']), limits: { maxTextureDimension2D: 16384 } };
  assert.equal(needs(adapter).requiredLimits.maxTextureDimension2D, 16384);
});
