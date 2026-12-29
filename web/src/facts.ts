// What a GPU is, as a browser sees it. Names as in the action device.describe (docs/cli.md)
export interface Facts {
  vendor: string; // browsers tell the vendor and the family, not the name of the GPU or its driver
  architecture: string;
  description: string;
  software: boolean; // no GPU: WebGPU runs on the processor
  fp16: boolean;
  subgroups?: [number, number]; // lanes of the smallest and the largest wave
  timestamps: boolean;
  small_images: boolean; // kernels write images of one and two 16-bit values
  storage_buffers: number; // per kernel
  storage_textures: number;
  group_memory: number; // bytes
  group_lanes: number;
}

export function describe({ info, features, limits }: GPUAdapter): Facts {
  return {
    vendor: info.vendor,
    architecture: info.architecture,
    description: info.description,
    software: info.isFallbackAdapter,
    fp16: features.has('shader-f16'),
    ...(features.has('subgroups') && { subgroups: [info.subgroupMinSize, info.subgroupMaxSize] as [number, number] }),
    timestamps: features.has('timestamp-query'),
    small_images: features.has('texture-formats-tier1'),
    storage_buffers: limits.maxStorageBuffersPerShaderStage,
    storage_textures: limits.maxStorageTexturesPerShaderStage,
    group_memory: limits.maxComputeWorkgroupStorageSize,
    group_lanes: limits.maxComputeInvocationsPerWorkgroup,
  };
}
