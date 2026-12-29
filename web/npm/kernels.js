// The kernels are a file beside this one, which bundlers find by this form of its address. Many have lines in common, so every line is in the file once
let all;
async function read() {
  const answer = await fetch(new URL('./kernels.json', import.meta.url));
  if (!answer.ok) throw new DOMException(`${answer.url}: ${answer.status}`, 'NetworkError');
  const { lines, kernels } = await answer.json();
  return Object.fromEntries(Object.entries(kernels).map(([name, kernel]) => [name, { ...kernel, wgsl: kernel.wgsl.map((i) => lines[i]).join('\n') }]));
}
export const kernels = () =>
  (all ??= read().catch((e) => {
    all = undefined;
    throw e;
  }));
