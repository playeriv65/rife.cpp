// Made by build.mjs: the kernels of src/engine/shaders/kernels.txt in WGSL, the numbers of their constants, the textures whose WIDTH_n and HEIGHT_n are
// constants too, and what each binding is ('read', 'read_write', 'uniform',
// or the type of a texture or sampler). In the package for npm they are a file of their own, which is read when it is first asked for (npm/kernels.js)
export type Kernels = Record<string, { wgsl: string; constants: number[]; textures: number[]; bindings: Record<number, string> }>;
export const kernels: () => Promise<Kernels>;
