// Where the engine and the model are for content.js: in the package. RIFE Kit for Android has them elsewhere (../webview/files.js)
const file = (name) => fetch(new URL(name, import.meta.url));

export const files = {
  model: () => file('files/model.gguf').then((r) => r.arrayBuffer()),
  plan: () => WebAssembly.compileStreaming(file('engine/plan.wasm')),
};
