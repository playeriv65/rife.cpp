// Made by build.mjs: a kernel of src/engine/shaders/kernels.txt in WGSL, the numbers of its constants, and what each binding is ('read', 'read_write', 'uniform',
// or the type of a texture or sampler)
export const kernels: Record<string, { wgsl: string; constants: number[]; bindings: Record<number, string> }>;
