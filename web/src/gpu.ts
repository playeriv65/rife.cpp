// Opens the GPU, and knows when it is gone or full: on a phone both happen while a film plays.

const failures = new WeakMap<GPUDevice, DOMException>();

// Whether the page is on a phone or tablet, whose browsers end a page or its GPU long before the memory is full
export const small = (): boolean => globalThis.matchMedia?.('(pointer: coarse)').matches ?? false;

// A device whose `destroy` gives its memory back at once. WebKit leaves that to the garbage collector unless every buffer and image is destroyed too
// (Source/WebGPU/WebGPU/Device.mm, Device::destroy)
export async function open(adapter: GPUAdapter, descriptor: GPUDeviceDescriptor): Promise<GPUDevice> {
  const device = await adapter.requestDevice(descriptor);
  const failed = (why: string) => failures.has(device) || failures.set(device, new DOMException(why, 'device_failed')); // the name as in docs/cli.md
  void device.lost.then(({ reason, message }) => reason === 'destroyed' || failed(message || 'lost'));
  device.addEventListener('uncapturederror', ({ error }) => error instanceof GPUOutOfMemoryError && failed(error.message || 'out of memory'));
  const made: (GPUBuffer | GPUTexture)[] = [];
  const kept = <T extends GPUBuffer | GPUTexture>(object: T): T => (made.push(object), object);
  const [buffer, texture, destroy] = [device.createBuffer.bind(device), device.createTexture.bind(device), device.destroy.bind(device)];
  device.createBuffer = (d) => kept(buffer(d));
  device.createTexture = (d) => kept(texture(d));
  device.destroy = () => {
    for (const object of made.splice(0)) object.destroy();
    destroy();
  };
  return device;
}

// Throws if there was no room for something that was asked for before, or the device is gone
export async function holds(device: GPUDevice): Promise<void> {
  device.pushErrorScope('out-of-memory'); // empty: what it answers comes after the errors of before
  await device.popErrorScope().catch(() => {});
  const failure = failures.get(device);
  if (failure) throw failure;
}

// Why something was thrown that needed the device: work that waits fails a little before the browser says that the device is gone
export async function causeOf(device: GPUDevice, e: unknown): Promise<unknown> {
  if (!failures.has(device)) await new Promise((done) => setTimeout(done, 200));
  return failures.get(device) ?? e;
}
