// Made by build.mjs: a kernel of src/engine/shaders/kernels.txt in WGSL, the numbers of its constants, the textures whose WIDTH_n and HEIGHT_n are
// constants too, and what each binding is ('read', 'read_write', 'uniform',
// or the type of a texture or sampler)
export const kernels: Record<string, { wgsl: string; constants: number[]; textures: number[]; bindings: Record<number, string> }>;
