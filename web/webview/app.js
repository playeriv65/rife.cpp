// The way between a page and RIFE Kit for Android (PageLink.kt). `rifeKit` is there only for scripts of the app: they live in a world of their own, which the page cannot reach. Questions and answers are
// JSON; a file comes as bytes, of which the first four are the number of the question (little endian). The scripts of a frame share this one
const connect = () => {
  const waiting = new Map();
  let last = 0;
  const told = {}; // by name: what the app tells this frame
  const answered = (id, value) => {
    waiting.get(id)?.(value);
    waiting.delete(id);
  };
  rifeKit.onmessage = ({ data }) => {
    if (typeof data !== 'string') return answered(new DataView(data).getUint32(0, true), data.slice(4));
    const { answer, name, value } = JSON.parse(data);
    if (answer) answered(answer, value ?? undefined);
    else told[name]?.(value);
  };
  const ask = (name, value) =>
    new Promise((done) => {
      waiting.set(++last, done);
      rifeKit.postMessage(JSON.stringify({ ask: name, value, id: last }));
    });
  return { ask, told, send: (bytes) => rifeKit.postMessage(bytes) };
};
export const app = (globalThis.rifeApp ??= connect());
